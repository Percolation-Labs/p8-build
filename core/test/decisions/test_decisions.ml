(* BOK-10 to BOK-16: decision blocks are read from commit messages, and a clause has one project. *)
open P8core

let block ?(sections = [ "Context"; "Decision"; "Consequences"; "Alternatives rejected" ]) title =
  let section name = Printf.sprintf "## %s\n\n%s of %s.\n\n- a point: with a colon\n" name name title in
  Printf.sprintf "Decision: %s\n\n%s" title (String.concat "\n" (List.map section sections))

let trailers = "\nClause: STK-9: stock is counted once\n\nCo-Authored-By: Someone <s@example.com>\nCard: stock\n"
let spec = "stock: a reservation never exceeds what is available\n\nTwo sentences.\n\nClause: STK-2: never more than available\n\n"
let commit sha time message = { Git.sha; author = "Kit"; time; message }
let get = function Some d -> d | None -> failwith "expected a decision"

(* The prefixes of the two real schematics in this repository. *)
let p8_build =
  { Decisions.name = "p8-build"; root = ""; prefixes = [ "PRC"; "JX"; "SCH"; "CLS"; "GIT"; "PCK"; "FLT"; "BOK"; "DB"; "SITE"; "STG"; "PRJ"; "STS"; "CLI"; "CORE"; "P8"; "SKL"; "BLD"; "ADR"; "REG"; "TRK" ] }

let shop = { Decisions.name = "shop"; root = "examples/shop"; prefixes = [ "ASP"; "STO"; "STK"; "PAY"; "ORD"; "API" ] }
let both = [ p8_build; shop ]

let with_trailers () =
  let d = get (Decisions.parse ~commit:"0123456789abcdef" (spec ^ block "Git is the only record" ^ trailers)) in
  assert (d.title = "Git is the only record" && d.commit = "0123456" && d.time = None);
  assert (d.context = "Context of Git is the only record.\n\n- a point: with a colon");
  assert (d.alternatives = "Alternatives rejected of Git is the only record.\n\n- a point: with a colon");
  assert (Decisions.missing d = [])

let without_block () =
  assert (Decisions.parse ~commit:"abc" (spec ^ trailers) = None);
  assert (Decisions.parse ~commit:"abc" "a title\n\n## Decision\n\nA heading alone is not a block.\nDecision:\n" = None)

let missing_section () =
  let d = get (Decisions.parse ~commit:"abc" (block ~sections:[ "Context"; "Decision"; "Alternatives rejected" ] "Stay low tech")) in
  assert (d.consequences = "" && d.decision <> "" && d.commit = "abc");
  assert (Decisions.missing d = [ "Consequences" ]);
  let d = get (Decisions.parse ~commit:"abc" "Decision: Bare\n\nCard: x\n") in
  assert (List.length (Decisions.missing d) = 4)

let in_order () =
  let history = [ commit "1111111aaaa" 0. (block "First"); commit "2222222bbbb" 86400. spec; commit "3333333cccc" 1797000000. (spec ^ block "Second" ^ trailers) ] in
  let ds = Decisions.of_commits history in
  assert (List.map (fun (d : Decisions.t) -> (d.title, d.commit, d.time)) ds = [ ("First", "1111111", Some 0.); ("Second", "3333333", Some 1797000000.) ]);
  ds

let contains text part =
  let n = String.length part in
  let rec at i = i + n <= String.length text && (String.sub text i n = part || at (i + 1)) in
  at 0

let chapter ds =
  let text = Decisions.chapter ds in
  List.iter (fun part -> assert (contains text part))
    [ "# Decisions\n"; "## 1. First\n\nCommit `1111111`, 1970-01-01\n"; "## 2. Second\n\nCommit `3333333`, 2026-12-11\n"; "### Alternatives rejected\n\nAlternatives rejected of Second." ];
  assert (not (contains text "Co-Authored-By") && not (contains text "STK-9"));
  let partial = get (Decisions.parse ~commit:"abc" (block ~sections:[ "Context" ] "Partial")) in
  assert (contains (Decisions.chapter [ partial ]) "### Decision\n\n_Not recorded._\n");
  assert (contains (Decisions.chapter [ partial ]) "Commit `abc`\n");
  assert (contains (Decisions.chapter []) "History holds no decision yet.")

let projects () =
  let of_ ?paths id = Decisions.project_of ?paths both id in
  assert (of_ "BOK-10" = Some "p8-build" && of_ "REG-1" = Some "p8-build");
  assert (of_ "STK-2" = Some "shop" && of_ "API-1" = Some "shop");
  (* The schematic is asked before the paths. *)
  assert (of_ ~paths:[ "core/src/book.ml" ] "STK-2" = Some "shop");
  (* BRD and STORY are listed by neither schematic. *)
  assert (of_ "BRD-3" = Some "p8-build" && of_ "STORY-1" = Some "p8-build");
  assert (of_ ~paths:[ "examples/shop/shop/orders/interface.py" ] "STORY-1" = Some "shop");
  assert (of_ ~paths:[ "examples/shopfront/x.py" ] "STORY-1" = Some "p8-build");
  assert (of_ ~paths:[ "examples/shop/a.py"; "tools/p8.py" ] "STORY-1" = Some "p8-build");
  assert (Decisions.project_of [ shop ] "BRD-3" = None);
  assert (Decisions.project_of ~paths:[ "tools/p8.py"; "examples/shop/a.py" ] [ shop ] "BRD-3" = Some "shop");
  (* A prefix two projects list is settled by the paths, then by the root. *)
  let twin = { shop with name = "twin"; root = "examples/twin" } in
  assert (Decisions.project_of ~paths:[ "examples/twin/a.py" ] [ p8_build; shop; twin ] "STK-2" = Some "twin");
  assert (Decisions.project_of [ p8_build; shop; twin ] "STK-2" = Some "p8-build")

let () =
  with_trailers ();
  without_block ();
  missing_section ();
  chapter (in_order ());
  projects ();
  print_endline "decisions: 5 groups of checks pass"
