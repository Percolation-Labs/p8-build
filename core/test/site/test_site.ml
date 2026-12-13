(* The data of the site. *)
open P8core
open Support

let has s sub =
  let n = String.length sub in
  let rec from i = i + n <= String.length s && (String.sub s i n = sub || from (i + 1)) in
  from 0

let ev body = Result.get_ok (Git.parse_event body)
let nth j n = match j with `List l -> List.nth l n | _ -> `Null

let inputs () : Site.inputs =
  let s = Result.get_ok (Schematic.of_string ~default_name:"x" schematic_text) in
  let stage = { Stage.name = "check"; gates = true; run = (fun _ -> Stage.pass "fine") } in
  let fault module_id killed_by = { Faults.module_id; kind = "cmp"; line = 3; killed_by } in
  { Site.generated = "2026-01-01T00:00:00Z"; commit = Some "abc1234"; schematic = s; config = Schematic.no_config;
      board = [ Result.get_ok (Jx.parse {|{"id":"stock","module":"stock","status":"doing","owner":"Bram"}|}) ];
      events = [ ev {|{"kind":"claim","t":1.0,"agent":"Bram","card":"stock"}|}; ev {|{"kind":"test","t":2.0,"agent":"Bram","module":"stock","rc":0,"secs":0.4}|};
          ev {|{"kind":"progress","t":2.5,"agent":"Bram","card":"stock","step":1,"of":3,"note":"first"}|};
          ev {|{"kind":"progress","t":3.5,"agent":"Bram","card":"stock","step":2,"of":3,"note":"tables"}|};
          ev {|{"kind":"progress","t":4.5,"agent":"Mia","card":"needs-store","step":1,"of":2,"note":"elsewhere"}|} ];
      trunk = [ { Git.sha = "a"; author = "Bram"; time = 10.; message = "" } ];
      clauses = Clause.of_commits [ ("a", "Clause: STK-1: one\nClause: STO-1: kept\nClause: STORY-1: a story\nClause: STK-2: gone\nSupersedes: STK-2") ];
      stages = [ Stage.run stage ];
      faults = Some ([ "tests/stock/test_contract.py::test_a"; "tests/store/test_contract.py::test_b" ], [ fault "stock" [ "tests/stock/test_contract.py::test_a" ]; fault "stock" [] ]);
      trunk_builds = [ ev {|{"kind":"build","t":3.0,"commit":"c1","covered":4,"broke":false}|}; ev {|{"kind":"build","t":4.0,"commit":"c2","covered":6,"broke":true}|} ];
      last_trunk = None; flashed = [ "Mia"; "Bram" ]; stated = true; topology = ([], []) }

let module_tests inputs =
  let d = Site.data inputs in
  let at path = List.fold_left Jx.field d path in
  let stock = nth (at [ "modules" ]) 1 and store = nth (at [ "modules" ]) 0 in
  check "the data carries its time and its commit" (Jx.str d "generated" = "2026-01-01T00:00:00Z" && Jx.str d "commit" = "abc1234");
  check "a module takes status and owner from its card on the board" (Jx.str stock "status" = "doing" && Jx.str stock "owner" = "Bram" && Jx.str stock "card" = "stock");
  check "a module with no card has no status" (Jx.field store "status" = `Null && Jx.field store "card" = `Null);
  let left = Result.get_ok (Jx.parse {|{"id":"rows","module":"store","status":"done","owner":"Mia"}|}) in
  let kept = nth (Jx.field (Site.data { inputs with board = inputs.board @ [ left ] }) "modules") 0 in
  check "SITE-41 a module whose cards are done and out of the drawing keeps its card, status and owner"
    (Jx.str kept "card" = "rows" && Jx.str kept "status" = "done" && Jx.str kept "owner" = "Mia");
  check "a module lists its live clauses, its tests and its fault score"
    (Jx.strings stock "clauses" = [ "STK-1" ] && Jx.strings stock "tests" = [ "tests/stock/test_contract.py::test_a" ]
    && Jx.to_line (Jx.field stock "faults") = {|{"planted":2,"caught":1}|} && Jx.field store "faults" = `Null);
  check "a module has its recorded test runs, and the events carry every one of them"
    (Jx.to_line (Jx.field stock "test_runs") = {|{"runs":1,"last_secs":0.4,"last_rc":0}|}
    && List.map (fun r -> Jx.str r "module") (Jx.list (at [ "events" ]) "test_runs") = [ "stock" ]);
  check "arrows name both ends" (Jx.to_line (at [ "arrows" ]) = {|[{"from":"stock","to":"store"}]|});
  check "a card has its claim time and no done time" (Jx.float_opt (nth (at [ "cards" ]) 0) "claimed" = Some 1.0 && Jx.field (nth (at [ "cards" ]) 0) "done" = `Null)

let card_tests inputs =
  let d = Site.data inputs in
  let at path = List.fold_left Jx.field d path in
  let taken = Result.get_ok (Jx.parse {|{"id":"needs-store","module":"store","status":"open","owner":null,"surface":["store","stock"],"title":"Needs on store"}|}) in
  let held = Jx.list (Site.data { inputs with board = inputs.board @ [ taken ] }) "cards" in
  check "SITE-35 a card opened on the board that the schematic does not draw is in the data, with its title, module, status and surface"
    (List.map (fun c -> Jx.str c "id") held = [ "stock"; "needs-store" ]
    && Jx.to_line (`List [ Jx.field (List.nth held 1) "title"; Jx.field (List.nth held 1) "module"; Jx.field (List.nth held 1) "status"; Jx.field (List.nth held 1) "surface" ])
       = {|["Needs on store","store","open",["store","stock"]]|});
  check "a card missing from the board is open"
    (Jx.str (nth (Jx.field (Site.data { inputs with board = [] }) "cards") 0) "status" = "open");
  check "an agent has its activity" (Jx.to_line (nth (at [ "agents" ]) 0) = {|{"agent":"Bram","trunk_commits":1,"claims":1,"closed":0,"test_runs":1,"events":4,"last_seen":3.5}|});
  check "SITE-40 a card carries the last progress recorded for it, and no card takes another card's"
    (Jx.to_line (Jx.field (nth (at [ "cards" ]) 0) "progress") = {|{"t":3.5,"agent":"Bram","card":"stock","step":2,"of":3,"note":"tables"}|}
    && Jx.to_line (Jx.field (List.nth (Jx.list (Site.data { inputs with board = inputs.board @ [ Result.get_ok (Jx.parse {|{"id":"needs-store","module":"store","status":"open"}|}) ] }) "cards") 1) "progress")
       = {|{"t":4.5,"agent":"Mia","card":"needs-store","step":1,"of":2,"note":"elsewhere"}|});
  check "a card that names no surface works on its own module" (Jx.strings (nth (at [ "cards" ]) 0) "surface" = [ "stock" ]);
  let wide = Result.get_ok (Schematic.of_string ~default_name:"x" {|{"name":"w","package":"w","modules":[{"id":"a","name":"A","layer":"domain","prefix":"A"},{"id":"b","name":"B","layer":"domain","prefix":"B"}],"arrows":[],"cards":[{"id":"c","module":"a","title":"t","surface":["a","b"]}]}|}) in
  check "a card carries the surface the schematic names for it"
    (Jx.strings (nth (Jx.field (Site.data { inputs with schematic = wide }) "cards") 0) "surface" = [ "a"; "b" ]);
  check "a card with no progress recorded has none" (Jx.field (nth (Jx.field (Site.data { inputs with events = [] }) "cards") 0) "progress" = `Null)

let page_tests inputs =
  let d = Site.data inputs in
  let at path = List.fold_left Jx.field d path in
  check "the signal names its branch, the project and only the agents with a file on it"
    (Jx.to_line (at [ "signal" ]) = {|{"branch":"p8-now","project":"shop","agents":["Bram","Mia"]}|}
    && Jx.strings (Jx.field (Site.data { inputs with flashed = [] }) "signal") "agents" = []);
  check "SITE-36 the state names the board branch and the project, and says whether the file was there at the build"
    (Jx.to_line (at [ "state" ]) = {|{"branch":"p8-board","project":"shop","written":true}|}
    && not (Jx.bool (Jx.field (Site.data { inputs with stated = false }) "state") "written"));
  check "a part the shell names is set inside the page, and a file that is no part stays named"
    (Site.inline ~shell:{|<link rel="stylesheet" href="a.css"><script src="data.js"></script><script src="b.js"></script>|} ~parts:[ ("a.css", "p {}\n"); ("b.js", "go();\n") ]
    = "<style>\np {}\n</style><script src=\"data.js\"></script><script>\ngo();\n</script>");
  check "the page written names its data and none of its parts"
    (has Site.page {|src="data.js"|} && List.for_all (fun (name, _) -> not (has Site.page ("\"" ^ name ^ "\""))) Site_page.parts);
  check "clauses are grouped by prefix with the module that owns each"
    (List.map (fun g -> (Jx.str g "prefix", Jx.str_opt g "module")) (Jx.list (at [ "clauses" ]) "live") = [ ("STK", Some "stock"); ("STO", Some "store"); ("STORY", None) ]);
  check "superseded clauses and stories are listed"
    (List.map (fun c -> Jx.str c "id") (Jx.list (at [ "clauses" ]) "superseded") = [ "STK-2" ]
    && List.map (fun c -> Jx.str c "id") (Jx.list (at [ "clauses" ]) "stories") = [ "STORY-1" ]);
  check "the stages of this build are recorded" (Jx.str (nth (at [ "build"; "stages" ]) 0) "result" = "PASS" && Jx.bool (nth (at [ "build"; "stages" ]) 0) "gates");
  check "fault results count idle tests" (Jx.int_opt (at [ "faults" ]) "planted" = Some 2 && Jx.strings (at [ "faults" ]) "idle_tests" = [ "tests/store/test_contract.py::test_b" ]);
  check "merges and breaks are summed over the recorded trunk builds" (Jx.int_opt (at [ "trunk" ]) "merges" = Some 10 && Jx.int_opt (at [ "trunk" ]) "breaks" = Some 1);
  check "no fault results is null" (Jx.field (Site.data { inputs with faults = None }) "faults" = `Null);
  let js = Site.data_js d in
  check "data.js assigns the same value to window.P8_DATA"
    (String.sub js 0 17 = "window.P8_DATA = " && Jx.parse (String.sub js 17 (String.length js - 19)) = Ok d)

let () =
  let i = inputs () in
  module_tests i;
  card_tests i;
  page_tests i;
  finish ()
