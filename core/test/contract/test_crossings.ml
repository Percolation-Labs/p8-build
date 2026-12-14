(* What the core reads of a source by itself, and the crossings it finds in what is read. *)
open P8core

let checks = ref 0
let check what got want =
  incr checks;
  if got <> want then (
    Printf.printf "FAIL %s\n  got:  %s\n  want: %s\n" what (String.concat " | " got) (String.concat " | " want);
    exit 1)

let source = {ml|(* refs/heads/not, "no", (* nested *) '"' *)
let log = "refs/heads/shop-log"
let quote = '"' and raw = {|a " in it|}
let shop = Sys.getenv_opt "SHOP_X"

let rec pick x = function
  | A | B -> { x with a = "|" }
  | C -> if x then 1 else 2
and other (f : [ `A | `B ]) = match f with `A -> 1 | `B -> 2

module M = struct
  let inside = match 1 with _ -> 2
end
let () =
  print quote|ml}

let ocaml () =
  let f = Facts.ocaml "lib/a.ml" source in
  check "CHK-29 the literals of OCaml, none from a comment or a quoted string, with their lines"
    (List.map (fun (l : Ocaml_text.literal) -> Printf.sprintf "%d %s" l.line l.text) f.literals) [ "2 refs/heads/shop-log"; "4 SHOP_X"; "7 |" ];
  check "CHK-29 the environment it reads" f.env [ "SHOP_X" ];
  check "CHK-29 each top-level function with its lines and branches"
    (List.map (fun (f : Facts.func) -> Printf.sprintf "%d %s %d %d" f.line f.name f.lines f.branches) f.functions)
    [ "2 log 1 0"; "3 quote 1 0"; "4 shop 1 0"; "6 pick 3 3"; "9 other 1 2"; "14 () 2 0" ];
  check "CHK-29 a test gives no function" (List.map (fun (f : Facts.func) -> f.name) (Facts.ocaml "lib/a_test.ml" source).functions) []

let texts () =
  let lines content = match Facts.text "a" content with Some t -> string_of_int t.text_lines | None -> "not text" in
  check "CHK-13 lines of a text, with and without a last newline, and what is not text"
    (List.map lines [ ""; "a"; "a\n"; "a\nb"; "a\000b"; "\xff\xfe" ]) [ "0"; "1"; "1"; "2"; "not text"; "not text" ]

let schematic things edges =
  let text = Printf.sprintf {|{"name": "x", "package": "x", "arrows": [], "things": [%s], "edges": [%s],
    "modules": [{"id": "a", "layer": "domain", "prefix": "A", "homes": ["a"]}, {"id": "b", "layer": "domain", "prefix": "B", "homes": ["b"]}]}|} things edges in
  match Schematic.of_string ~default_name:"x" text with Ok s -> s | Error e -> failwith e

let names ?(env = []) path literals = { (Facts.source path) with env; literals = List.map (fun (line, text) -> { Ocaml_text.line; text }) literals }
let undrawn ?(things = "") ?(edges = "") sources = List.map fst (Crossings.undrawn (schematic things edges) ~settings:[ "flow.agents" ] sources)
let things_of sources = List.map (fun (_, what) -> List.hd (String.split_on_char ':' (String.concat ":" (String.split_on_char ',' what)))) (Crossings.undrawn (schematic "" "") ~settings:[ "flow.agents" ] sources)

let crossings () =
  let is thing = thing ^ " is touched by the modules a" in
  let both x y = things_of [ names "a/x.py" x; names "b/y.py" y ] in
  check "CHK-30 a ref, by its full name or by its bare one" (both [ (1, "refs/heads/shop-log") ] [ (1, "shop-log") ]) [ is "ref shop-log" ];
  check "CHK-30 a plain word is no ref" (both [ (1, "refs/heads/main") ] [ (1, "main") ]) [];
  check "CHK-30 a file, whatever its folder" (both [ (1, "data/ledger.json") ] [ (1, "ledger.json") ]) [ is "file ledger.json" ];
  check "CHK-30 a setting, by its key or by its parts on one line" (both [ (1, "flow.agents") ] [ (4, "flow"); (4, "agents") ]) [ is "setting flow.agents" ];
  check "CHK-30 the parts of a setting on two lines of Python name nothing" (both [ (1, "flow.agents") ] [ (4, "flow"); (5, "agents") ]) [];
  check "CHK-30 OCaml reads a section once and its names after it" (things_of [ names "a/x.py" [ (1, "flow.agents") ]; names "b/y.ml" [ (4, "flow"); (9, "agents") ] ]) [ is "setting flow.agents" ];
  check "CHK-30 an environment variable" (things_of [ names ~env:[ "SHOP_X" ] "a/x.py" []; names ~env:[ "SHOP_X" ] "b/y.ml" [] ]) [ is "env SHOP_X" ];
  let two = [ names "a/x.py" [ (1, "ledger.json"); (2, "bin/tool") ]; names "b/y.py" [ (1, "ledger.json") ] ] in
  let drawn = {|{"id": "file ledger.json", "owner": "a"}|} in
  check "CHK-30 a drawn thing needs an edge from a module that does not own it" (undrawn ~things:drawn two) [ "b/y.py" ];
  check "CHK-30 with the edge it is drawn" (undrawn ~things:drawn ~edges:{|{"from": "b", "to": "file ledger.json", "does": "read"}|} two) [];
  check "CHK-30 a command is named where it is drawn" (undrawn ~things:{|{"id": "command tool", "owner": "b"}, {"id": "file ledger.json", "owner": "a"}|} two) [ "a/x.py"; "b/y.py" ];
  check "CHK-30 a test and one module alone cross nothing" (undrawn [ List.hd two; names "b/tests/y.py" [ (1, "ledger.json") ] ]) []

let drawing () =
  let said things edges = Crossings.drawing (schematic things edges) in
  let thing = {|{"id": "type Row", "owner": "a"}|} in
  check "CHK-31 a sound drawing" (said thing {|{"from": "b", "to": "type Row", "does": "read"}, {"from": "a", "to": "b", "carries": "type Row"}|}) [];
  check "CHK-31 a thing drawn twice, and one of no kind or no owner" (said (thing ^ "," ^ thing ^ {|,{"id": "odd", "owner": "nobody"}|}) "")
    [ "thing type Row is drawn twice"; {|thing odd needs an id "<kind> <name>" with a kind of type, ref, file, setting, env, command, and an owner that is a module|} ];
  check "CHK-31 edges from nobody, to nothing, and a flow of what is not a type"
    (said (thing ^ {|,{"id": "file f.json", "owner": "a"}|}) {|{"from": "c", "to": "type Row", "does": "read"}, {"from": "b", "to": "type Row", "does": "eat"}, {"from": "a", "to": "b", "carries": "file f.json"}|})
    [ "edge c -> type Row starts from c, which is not a module"; "edge b -> type Row: an edge goes to a drawn thing and does one of read, write, run";
      "edge a -> b carries file f.json: a flow goes to a module and carries a drawn type" ]

let () =
  List.iter (fun f -> f ()) [ ocaml; texts; crossings; drawing ];
  Printf.printf "crossings: %d checks pass\n" !checks
