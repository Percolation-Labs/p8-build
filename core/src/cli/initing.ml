open Resolving

let assoc = function `Assoc l -> l | _ -> []
let stop fmt = Printf.ksprintf (fun s -> raise (Stop s)) fmt
let reserved = [ ("contracts", "CON"); ("app", "ACC"); ("project", "PRJ") ]  (* the modules no builder holds *)
let taken = [ ("util", "tests/util.py, the helper every contract test imports"); ("acceptance", "tests/acceptance, the acceptance tests of the join") ]

type asked = { root : string; package : string; mods : string list; adding : bool; accepting : string option; tool : string; entry : string }

(* Pure. Each module's clause prefix: its first three capitals, made unique, the design modules keeping theirs. *)
let prefixes mods =
  let letters m = String.concat "" (List.map (String.make 1) (List.filter (fun c -> c >= 'A' && c <= 'Z') (List.of_seq (String.to_seq (String.uppercase_ascii m))))) in
  let rec free seen base p n = if List.mem p seen then free seen base (sprintf "%s%d" base n) (n + 1) else p in
  let step (seen, out) m =
    let l = letters m in
    let base = if l = "" then "MOD" else String.sub l 0 (min 3 (String.length l)) in
    let p = free seen base base 2 in
    (p :: seen, (m, p) :: out) in
  List.rev (snd (List.fold_left step (List.map snd reserved, []) mods))

(* Stop on a name that cannot be a package or a module. *)
let usable package mods =
  let ident w = w <> "" && (match w.[0] with 'a' .. 'z' -> true | _ -> false) && String.for_all (function 'a' .. 'z' | '0' .. '9' | '_' -> true | _ -> false) w in
  List.iter (fun w -> if not (ident w) then stop "p8 init: '%s' is not a usable name. Use lower case letters, digits and underscores." w) (package :: mods);
  List.iter (fun m ->
      if List.mem_assoc m reserved then stop "p8 init: '%s' is the name of a design module. Choose another name for the module you build." m;
      Option.iter (stop "p8 init: a module named '%s' would hide %s. Choose another name." m) (List.assoc_opt m taken)) mods;
  if List.length (List.sort_uniq compare mods) <> List.length mods then stop "p8 init: a module is listed twice"

let about =
  "This file is the source. Boxes are modules, arrows are allowed dependencies. Nothing may import across a missing arrow. NO PATTERNS. Every tracked file belongs to exactly one module: the module lists the file by its full path in files, or the file sits under one of the module's homes, and a listed file wins over a home. A built module owns its implementation folder {pkg}/<module>/_impl and its test folder tests/<module>, and nothing else. The module contracts belongs to the design stage: it lists every interface.py, every test_contract.py and every package marker by full path, and its home is fakes. So an interface and its implementation are never in the same module, and the agent that builds a module cannot commit a change to its contract, its fake or its gating tests. The module app belongs to the join stage: the composition root and the acceptance tests. The module project holds this folder and the README. A card names modules in surface and its box is exactly those modules. No box is written by hand."

let strings l = `List (List.map (fun s -> `String s) l)

let a_module id name layer prefix homes files =
  `Assoc [ ("id", `String id); ("name", `String name); ("layer", `String layer); ("tier", `Null); ("prefix", `String prefix); ("table", `Null); ("homes", strings homes); ("files", strings files) ]

(* The built modules, each owning its implementation folder and its test folder, then the three no builder holds. *)
let modules package pre =
  let mods = List.map fst pre in
  let built = List.map (fun (m, p) -> a_module m (String.capitalize_ascii m) "domain" p [ sprintf "%s/%s/_impl" package m; "tests/" ^ m ] []) pre in
  let markers = List.concat_map (fun m -> [ sprintf "%s/%s/__init__.py" package m; sprintf "%s/%s/interface.py" package m ]) mods in
  built
  @ [ a_module "contracts" "Contracts" "group" "CON" [ "fakes" ] (markers @ List.map (sprintf "tests/%s/test_contract.py") mods @ [ "tests/__init__.py"; "tests/util.py" ]);
      a_module "app" "Composition root" "composition" "ACC" [ "tests/acceptance" ] [ package ^ "/__init__.py"; package ^ "/app.py" ];
      a_module "project" "Project" "group" "PRJ" [ ".p8"; "tests/project" ] [ ".gitignore"; "README.md" ] ]

(* With modules, one building card for each. From a name alone, the founding cards. *)
let draft project package pre =
  let cards = List.map (fun (m, _) -> `Assoc [ ("id", `String m); ("module", `String m); ("title", `String ("Build " ^ m)); ("surface", strings [ m ]) ]) pre in
  `Assoc [ ("name", `String project); ("package", `String package); ("about", `String (Founding.replace_all ~sub:"{pkg}" package about));
           ("status", `String "draft, not signed off"); ("modules", `List (modules package pre)); ("arrows", `List []);
           ("cards", `List (if cards = [] then Founding.cards () else cards)) ]

(* Write a file that is not there yet. One that is there is the project's own and is never written over. *)
let write path text = if not (Sys.file_exists path) then (Proc.mkdir_p (Filename.dirname path); Proc.write_file path text)
let json j = Board_json.in_order 2 j ^ "\n"
let home a = a.tool

let no_philosophy =
  "# Philosophy\n\nNot signed off. This copy of p8 did not carry the philosophy of P8 Build, so it is not here. Copy .p8/contracts/philosophy.md from the P8 Build repository before any agent starts.\n"
let ours = "\n## This project\n\nNot signed off. What this project believes and what it refuses, beyond the above, as short statements an agent can decide from.\n"

(* The schematic, the skills and the rules any project holds; the philosophy of P8 Build as the running copy carries
   it, and stubs for the language and the design. Says whether this copy carried the philosophy. *)
let settle a schematic =
  let p8 = Filename.concat a.root ".p8" in
  write (Filename.concat p8 "schematic.json") (json schematic);
  let skills = Filename.concat p8 "skills" in
  (if not (Sys.file_exists skills) then match Proc.run "cp" [ "-R"; Filename.concat (home a) "skills"; skills ] with Ok _ -> () | Error f -> stop "p8 init: the skills could not be copied: %s" (Proc.failure_line f));
  Proc.write_file (Filename.concat p8 "rules.json") (Proc.read_file (List.fold_left Filename.concat (home a) [ "tools"; "p8_rules.json" ]));
  let philosophy = List.fold_left Filename.concat (home a) [ ".p8"; "contracts"; "philosophy.md" ] in
  let carried = Sys.file_exists philosophy in
  let soft = Filename.concat p8 "contracts" in
  write (Filename.concat soft "philosophy.md") ((if carried then Proc.read_file philosophy else no_philosophy) ^ ours);
  write (Filename.concat soft "language.md") "# Language\n\nNot signed off. One word for one thing. List the words the product uses and the words it never uses.\n";
  write (List.fold_left Filename.concat soft [ "design"; "README.md" ]) "# Design language\n\nNot signed off. Put the HTML mockups here. A mockup is the contract.\n";
  carried

(* Every setting at its default, as the core declares them, so the file and p8 settings never differ. *)
let settings root =
  let groups = List.fold_left (fun acc (s : Settings.t) ->
      let g, k = match String.index_opt s.key '.' with Some i -> (String.sub s.key 0 i, String.sub s.key (i + 1) (String.length s.key - i - 1)) | None -> (s.key, "") in
      let v = if s.default = `Null then `Int (Settings.processors ()) else s.default in
      if List.mem_assoc g acc then List.map (fun (g', vs) -> if g' = g then (g', vs @ [ (k, v) ]) else (g', vs)) acc else acc @ [ (g, [ (k, v) ]) ]) [] Settings.all in
  write (List.fold_left Filename.concat root [ ".p8"; "config.json" ]) (json (`Assoc (List.map (fun (g, vs) -> (g, `Assoc vs)) groups)))

(* The files in the places init writes to: read before and after it writes, the difference is what it wrote. *)
let files_there root package =
  let rec walk rel =
    let full = Filename.concat root rel in
    match (Unix.lstat full).st_kind with
    | Unix.S_DIR -> List.concat_map (fun n -> walk (Filename.concat rel n)) (List.sort compare (Array.to_list (Sys.readdir full)))
    | Unix.S_LNK when (try Sys.is_directory full with Sys_error _ -> false) -> []
    | _ -> [ rel ]
    | exception Unix.Unix_error _ -> [] in
  List.filter (fun f -> Sys.file_exists (Filename.concat root f)) [ ".gitignore"; "README.md" ] @ List.concat_map walk [ ".p8"; package; "fakes"; "tests" ]

(* Commit the files init wrote and no other, each by its name, then name what was in the folder before. *)
let first_commit root wrote =
  ignore (git ~stdin:(String.concat "\000" wrote) root [ "--literal-pathspecs"; "add"; "-f"; "--pathspec-from-file=-"; "--pathspec-file-nul" ]);
  let subject = sprintf "project: %s starts as p8 init made it, with its founding on the board" (Filename.basename root) in
  (match run root [ "commit"; "-q"; "-m"; subject ] with
   | Ok _ -> ()
   | Error e -> Printf.printf "p8 init: the first commit could not be made (%s). What init wrote is staged. Commit it before the first card: git commit -m \"project: the start\"\n"
                  (match List.rev (lines e) with l :: _ -> l | [] -> "git said nothing"));
  let seen = String.split_on_char '\000' (Result.value (run root [ "status"; "--porcelain"; "-z" ]) ~default:"") in
  let left = List.filter_map (fun f -> if String.starts_with ~prefix:"?? " f then Some (String.sub f 3 (String.length f - 3)) else None) seen in
  if left <> [] then
    Printf.printf "p8 init: left alone and not committed, because it was here before: %s%s. p8 commit stops at a file in no module, so name what is not part of the project in .gitignore.\n"
      (String.concat ", " (List.filteri (fun i _ -> i < 8) left)) (if List.length left > 8 then sprintf " and %d more" (List.length left - 8) else "")

(* A Git repository if the folder is in none, the settings, the board and the guard; a project started from a name
   alone in a repository of its own gets its first commit, so the first founding card starts from a clean trunk. *)
let start_board a ~founding before =
  let inside = Result.is_ok (run a.root [ "rev-parse"; "--show-toplevel" ]) in
  if not inside then ignore (git a.root [ "init"; "-q"; "-b"; "main" ]);
  settings a.root;
  let wrote = List.sort compare (List.filter (fun f -> not (List.mem f before)) (files_there a.root a.package)) in
  (match Project.load a.root with Ok p -> Boarding.board p ~entry:a.entry | Error e -> stop "p8 init: %s" e);
  if founding && not inside then first_commit a.root wrote
  else if founding then
    Printf.printf "p8 init: this folder is inside a Git repository that was here before. Commit what init wrote before the first card, and nothing else: git add %s && git commit\n"
      (String.concat " " (".p8" :: List.filter_map (fun f -> if String.starts_with ~prefix:".p8/" f then None else Some (Verifying.quote f)) wrote))

(* What the language gives the project: its files by path, and what the first build would lack. *)
let found a ~fresh pre =
  let said = Accepting.asked a.root "found" [ ("new", `String (if fresh then Filename.basename a.root else "")); ("modules", `List (List.map (fun (m, p) -> strings [ m; p ]) pre)) ] in
  let files = match Jx.field said "files" with `Assoc l -> List.filter_map (fun (f, t) -> match t with `String t -> Some (f, t) | _ -> None) l | _ -> [] in
  (files, Jx.strings said "missing")

(* A project made in a folder: its schematic, settings, contracts, code and board, from a name or with its modules. *)
let make a =
  Proc.mkdir_p a.root;
  let before = files_there a.root a.package and project = Filename.basename a.root and pre = prefixes a.mods in
  let carried = settle a (draft project a.package pre) in
  let files, missing = found a ~fresh:true pre in
  List.iter (fun (f, text) -> write (Filename.concat a.root f) text) files;
  start_board a ~founding:(a.mods = []) before;
  Printf.printf "project %s is ready in %s\n" project a.root;
  if a.mods <> [] then Printf.printf "next: fill in the contracts under %s/, add the arrows to .p8/schematic.json, then commit the design.\n" a.package
  else print_string "next: p8 status --cards lists the founding cards, in order. Start with: p8 claim 1-brief --agent <your name>\n      The claim prints what the card says: what to do, its rule and what closes it.\n";
  if not carried then print_endline "p8 init: this copy of p8 does not carry the philosophy of P8 Build. .p8/contracts/philosophy.md says so and is not signed off.";
  List.iter print_endline missing

(* The fourth founding card: the modules join the schematic, and the card that writes their contracts is given them. *)
let refuse_unclaimed (p : Project.t) =
  match Board.read_card p.repo ~project:p.schematic.name "4-schematic" with
  | Ok (Some (_, c)) when c.status = Card_types.Doing -> ()
  | _ -> stop "p8 init: the modules are the work of the card 4-schematic, and nobody holds it. Nothing was changed. Claim it first: p8 claim 4-schematic --agent <you>"

(* Pure. The schematic with these modules drawn, and the card 5-interfaces given them with the contracts. *)
let with_modules a pre raw =
  let surface c = `Assoc (List.map (fun (k, v) -> if k = "surface" then (k, strings ("contracts" :: a.mods)) else (k, v)) (assoc c)) in
  let card c = if Jx.str c "id" = "5-interfaces" then surface c else c in
  let field (k, v) = if k = "modules" then (k, `List (modules a.package pre)) else if k = "cards" then (k, `List (List.map card (Jx.list raw "cards"))) else (k, v) in
  `Assoc (List.map field (assoc raw))

let add_modules a ~put =
  let p = match Project.load a.root with Ok p -> p | Error e -> stop "p8 init: %s" e in
  refuse_unclaimed p;
  let pre = prefixes a.mods in
  let files, _ = found a ~fresh:false pre in
  put p ((".p8/schematic.json", json (with_modules a pre p.schematic.raw)) :: List.filter (fun (f, _) -> not (Sys.file_exists (Filename.concat a.root f))) files);
  Printf.printf "added %d modules to .p8/schematic.json: %s\n" (List.length pre) (String.concat ", " a.mods);
  print_endline "next: add the arrows, run p8 check and p8 init, then commit the card 4-schematic with --leave-unowned."

type words = { dir : string option; package_ : string option; modules_ : string; accept : string option; tool_ : string; entry_ : string; project : string }

let options =
  [ ("--package", fun w v -> { w with package_ = Some v }); ("--modules", fun w v -> { w with modules_ = v }); ("--tool", fun w v -> { w with tool_ = v });
    ("--entry", fun w v -> { w with entry_ = v }); ("--project", fun w v -> { w with project = v }) ]

let rec parse w = function
  | [] -> Ok w
  | "--accept" :: name :: rest when not (String.starts_with ~prefix:"-" name) && w.dir <> None -> parse { w with accept = Some name } rest
  | "--accept" :: rest -> parse { w with accept = Some "" } rest
  | k :: v :: rest when List.mem_assoc k options -> parse ((List.assoc k options) w v) rest
  | d :: rest when w.dir = None && not (String.starts_with ~prefix:"-" d) -> parse { w with dir = Some d } rest
  | x :: _ -> Error ("unknown or incomplete option " ^ x)

(* What was asked: stops on a name that cannot be used and on a project that already has its modules. *)
let asked_of w root =
  let mods = List.filter (( <> ) "") (List.map String.trim (String.split_on_char ',' w.modules_)) in
  let founded = Sys.file_exists (List.fold_left Filename.concat root [ ".p8"; "schematic.json" ]) in
  let was = if founded then Accepting.schematic root else `Null in
  if founded && (mods = [] || not (Founding.is_founding (Jx.list was "cards")) || List.length (Jx.list was "modules") > List.length reserved) then
    stop "p8 init: %s is already a project" root;
  let fold = String.map (function 'a' .. 'z' | '0' .. '9' | '_' as c -> c | _ -> '_') (String.lowercase_ascii (Filename.basename root)) in
  let package = if founded then Jx.str was "package" else Option.value w.package_ ~default:fold in
  usable package mods;
  { root; package; mods; adding = founded; accepting = w.accept; tool = w.tool_; entry = w.entry_ }

(* Pure. A folder as an absolute path with no [.] or [..] in it, as Python's os.path.abspath gives it. *)
let absolute dir =
  let full = if Filename.is_relative dir then Filename.concat (Sys.getcwd ()) dir else dir in
  let step acc = function "" | "." -> acc | ".." -> (match acc with _ :: rest -> rest | [] -> []) | part -> part :: acc in
  "/" ^ String.concat "/" (List.rev (List.fold_left step [] (String.split_on_char '/' full)))

let run_words w =
  let put = Placing.put in
  match w.dir with
  | None -> ( match Project.load w.project with Ok p -> Boarding.board p ~entry:w.entry_ | Error e -> stop "p8: %s" e)
  | Some dir -> (
      let root = absolute dir in
      match w.accept with
      | Some name when Sys.file_exists (List.fold_left Filename.concat root [ ".p8"; "schematic.json" ]) -> Accepting.accept ~root ~name ~put
      | _ ->
          let a = asked_of w root in
          if a.adding then add_modules a ~put
          else (make a; Option.iter (fun name -> print_newline (); Accepting.accept ~root:a.root ~name ~put) a.accepting))

let usage = ("init", "init [DIR [--package NAME] [--modules a,b,c] [--accept [NAME]]] --tool HOME --entry P8: make a project in DIR, add its modules, or show and accept its founding; with no DIR, bring the board in step with the schematic and install the guard")

let main words =
  if List.exists (fun w -> w = "--help" || w = "-h") words then (
    print_endline "usage: p8 init DIR [--package NAME] [--modules a,b,c] [--accept [NAME]]\n\nMake a project. With DIR alone its board opens with the founding cards, and the modules are added at the card 4-schematic with: p8 init DIR --modules a,b,c";
    0)
  else
  match parse { dir = None; package_ = None; modules_ = ""; accept = None; tool_ = ""; entry_ = ""; project = "." } words with
  | Error e -> prerr_endline ("p8b: " ^ e); 2
  | Ok w -> ( try run_words w; 0 with Stop said -> flush stdout; prerr_endline said; 1)
