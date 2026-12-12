(* Tests for the pure parts of the core. No Git, no files, no language pack. *)
open P8core

let failures = ref 0

let check name ok =
  if not ok then begin
    incr failures;
    print_endline ("FAIL " ^ name)
  end
  else print_endline ("ok   " ^ name)

let ids cs = List.map (fun (c : Clause.t) -> c.id) cs

let clause_tests () =
  check "a clause line gives id and text"
    (Clause.parse_line "Clause: STK-2: a reservation never exceeds what is available"
    = Some (Clause.Introduces ("STK-2", "a reservation never exceeds what is available")));
  check "text may hold a colon" (Clause.parse_line "Clause: API-1: errors: always a body" = Some (Clause.Introduces ("API-1", "errors: always a body")));
  check "a supersedes line gives the id" (Clause.parse_line "Supersedes: STK-2 " = Some (Clause.Retires "STK-2"));
  check "other lines are not clauses"
    (List.for_all (fun l -> Clause.parse_line l = None) [ ""; "Clauses: STK-1, STK-2"; "  Clause: X-1: indented"; "Card: stock" ]);
  let st =
    Clause.of_commits
      [ ("aaaaaaaaaaaa", "stock: first\n\nClause: STK-1: one\nClause: STK-2: two\nClause: STK-10: ten");
        ("bbbbbbbbbbbb", "stock: second\n\nSupersedes: STK-2\nClause: STK-3: three\nSupersedes: NOPE-9");
        ("cccccccccccc", "stock: third\n\nClause: STK-1: one, said again\nClause: STORY-1: a story") ]
  in
  check "a superseded clause is no longer live, and ids sort by number" (ids st.live = [ "STK-1"; "STK-3"; "STK-10"; "STORY-1" ]);
  check "a superseded clause is kept as dead" (ids st.dead = [ "STK-2" ]);
  check "a clause said again takes the later text and commit"
    (List.exists (fun (c : Clause.t) -> c.id = "STK-1" && c.text = "one, said again" && c.commit = "cccccccc") st.live);
  let again = Clause.of_commits [ ("a", "Clause: X-1: old\nSupersedes: X-1"); ("b", "Clause: X-1: new") ] in
  check "an id can be introduced again after it was superseded" (ids again.live = [ "X-1" ] && ids again.dead = [ "X-1" ]);
  check "stories are STORY and ACC" (ids (List.filter Clause.is_story st.live) = [ "STORY-1" ] && Clause.prefix "ACC-12" = "ACC")

let schematic_text =
  {|{"name": "shop", "package": "shop",
     "modules": [{"id": "store", "name": "Store", "layer": "utility", "tier": "data", "prefix": "STO"},
                 {"id": "stock", "name": "Stock", "layer": "domain", "tier": null, "prefix": "STK"}],
     "arrows": [["stock", "store"]],
     "cards": [{"id": "stock", "module": "stock", "title": "Build stock", "box": ["shop/stock/_impl/*"]}]}|}

let schematic_tests () =
  (match Schematic.of_string ~default_name:"x" schematic_text with
  | Error e -> check ("the schematic parses: " ^ e) false
  | Ok s ->
      check "name, package and arrows are read" (s.name = "shop" && s.package = "shop" && s.arrows = [ ("stock", "store") ]);
      check "modules keep their order and a null tier is none"
        (List.map (fun (m : Schematic.module_) -> (m.id, m.tier)) s.modules = [ ("store", Some "data"); ("stock", None) ]);
      check "a card has its box" (List.map (fun (c : Schematic.card) -> c.box) s.cards = [ [ "shop/stock/_impl/*" ] ]);
      check "a prefix finds its module" (Option.map (fun (m : Schematic.module_) -> m.id) (Schematic.module_of_prefix s "STK") = Some "stock"));
  let bad text = Result.is_error (Schematic.of_string ~default_name:"x" text) in
  check "the name defaults to the folder"
    (match Schematic.of_string ~default_name:"folder" {|{"package": "p"}|} with Ok s -> s.name = "folder" | Error _ -> false);
  check "no package is an error" (bad {|{"name": "x"}|});
  check "an arrow to a module that is not drawn is an error" (bad {|{"package": "p", "modules": [{"id": "a"}], "arrows": [["a", "b"]]}|});
  check "text that is not JSON is an error" (bad "{");
  match Schematic.config_of_string {|{"testing": {"mode": "after-interfaces", "cap_per_surface": 6}, "quality": {"typed": true, "max_branches": 10}}|} with
  | Ok c -> check "the settings are read" (c.cap_per_surface = Some 6 && c.typed && c.max_branches = Some 10 && c.max_function_lines = None && c.pack = None)
  | Error e -> check ("the settings parse: " ^ e) false

let git_tests () =
  let log = "abc\x1fStock\x1f100\x1fstock: one\n\nClause: STK-1: one\n\x1e\ndef\x1fp8\x1f200\x1fshop: x\n\n{\"kind\": \"claim\", \"t\": 1.5, \"agent\": \"Stock\", \"card\": \"stock\", \"project\": \"shop\"}\n\x1e\n" in
  let commits = Git.parse_log log in
  check "a log is split into commits" (List.map (fun (c : Git.commit) -> (c.sha, c.author, c.time)) commits = [ ("abc", "Stock", 100.); ("def", "p8", 200.) ]);
  (match Git.event_of_body "{\"kind\": \"claim\", \"t\": 1.5, \"agent\": \"Stock\", \"card\": \"stock\"}\n" with
  | Some e -> check "a board event is read from a commit body" (e.kind = "claim" && e.t = 1.5 && e.agent = Some "Stock" && e.card = Some "stock")
  | None -> check "a board event is read from a commit body" false);
  check "a body that is not an event is skipped" (Git.event_of_body "just words" = None && Git.event_of_body "{broken" = None)

let faults_tests () =
  let f killed_by = { Faults.module_id = "stock"; kind = "cmp"; line = 1; killed_by } in
  let r = Faults.analyse ~tests:[ "a"; "b"; "c"; "d" ] [ f [ "a" ]; f [ "a"; "b" ]; f []; f [ "c"; "b" ] ] in
  check "faults are counted" (r.planted = 4 && r.caught = 3 && List.length r.uncaught = 1);
  check "a test with no fault of its own is idle" (r.idle = [ "b"; "c"; "d" ]);
  check "each test has its catches and its own catches" (r.per_test = [ ("a", 2, 1); ("b", 2, 0); ("c", 1, 0); ("d", 0, 0) ])

let book_db_cli_tests () =
  let s = Result.get_ok (Schematic.of_string ~default_name:"x" schematic_text) in
  let st = Clause.of_commits [ ("a", "Clause: STK-1: one\nClause: STORY-1: a story\nClause: ZZ-1: other") ] in
  let has sub text = let n = String.length sub in let rec go i = i + n <= String.length text && (String.sub text i n = sub || go (i + 1)) in go 0 in
  let clauses = (Book.clauses_chapter s st).body and stories = (Book.stories_chapter st).body in
  check "clauses are grouped under the module that owns the prefix" (has "## STK: Stock" clauses && has "## ZZ\n" clauses && has "**STK-1** one" clauses);
  check "the stories chapter holds only stories" (has "STORY-1" stories && not (has "STK-1" stories));
  check "the schematic chapter draws the arrows" (has "stock --> store" (Book.schematic_chapter s).body);
  check "the book has an index and three chapters" (List.length (Book.chapters s st) = 4);
  let ev body = Option.get (Git.event_of_body body) in
  let facts =
    Db.facts ()
      ~trunk:[ { Git.sha = "a"; author = "Stock"; time = 10.; message = "" }; { Git.sha = "b"; author = "Stock"; time = 30.; message = "" } ]
      ~events:[ ev {|{"kind":"claim","t":1.0,"agent":"Stock","card":"stock"}|}; ev {|{"kind":"test","t":2.0,"agent":"Stock","module":"stock","rc":0,"secs":0.4}|};
                ev {|{"kind":"done","t":5.0,"agent":"Stock","card":"stock"}|} ]
  in
  check "facts: one agent, one card with its time, one test run"
    (List.map Jx.to_line facts
    = [ {|{"fact":"agent","agent":"Stock","commits":2,"first":10.0,"last":30.0}|};
        {|{"fact":"card","card":"stock","agent":"Stock","claimed":1.0,"done":5.0,"secs":4.0,"commits":0}|};
        {|{"fact":"test_run","t":2.0,"agent":"Stock","module":"stock","rc":0,"secs":0.4}|} ]);
  let p = Result.get_ok (Pack.of_manifest ~dir:"/x/packs/py" {|{"name":"py","command":["python3","{pack}/pack.py"],"extensions":[".py"]}|}) in
  check "a pack manifest names its command" (p.command = [ "python3"; "/x/packs/py/pack.py" ] && p.name = "py")

let site_tests () =
  let s = Result.get_ok (Schematic.of_string ~default_name:"x" schematic_text) in
  let ev body = Option.get (Git.event_of_body body) in
  let stage = { Stage.name = "check"; gates = true; run = (fun _ -> Stage.pass "fine") } in
  let fault module_id killed_by = { Faults.module_id; kind = "cmp"; line = 3; killed_by } in
  let inputs =
    { Site.generated = "2026-01-01T00:00:00Z"; commit = Some "abc1234"; schematic = s; config = Schematic.no_config;
      board = [ Result.get_ok (Jx.parse {|{"id":"stock","module":"stock","status":"doing","owner":"Bram"}|}) ];
      events = [ ev {|{"kind":"claim","t":1.0,"agent":"Bram","card":"stock"}|}; ev {|{"kind":"test","t":2.0,"agent":"Bram","module":"stock","rc":0,"secs":0.4}|} ];
      trunk = [ { Git.sha = "a"; author = "Bram"; time = 10.; message = "" } ];
      clauses = Clause.of_commits [ ("a", "Clause: STK-1: one\nClause: STO-1: kept\nClause: STORY-1: a story\nClause: STK-2: gone\nSupersedes: STK-2") ];
      stages = [ Stage.run stage ];
      faults = Some ([ "tests/stock/test_contract.py::test_a"; "tests/store/test_contract.py::test_b" ], [ fault "stock" [ "tests/stock/test_contract.py::test_a" ]; fault "stock" [] ]);
      trunk_builds = [ ev {|{"kind":"build","t":3.0,"commit":"c1","covered":4,"broke":false}|}; ev {|{"kind":"build","t":4.0,"commit":"c2","covered":6,"broke":true}|} ];
      last_trunk = None }
  in
  let d = Site.data inputs in
  let at path = List.fold_left Jx.field d path in
  let nth j n = match j with `List l -> List.nth l n | _ -> `Null in
  let stock = nth (at [ "modules" ]) 1 and store = nth (at [ "modules" ]) 0 in
  check "the data carries its time and its commit" (Jx.str d "generated" = "2026-01-01T00:00:00Z" && Jx.str d "commit" = "abc1234");
  check "a module takes status and owner from its card on the board" (Jx.str stock "status" = "doing" && Jx.str stock "owner" = "Bram" && Jx.str stock "card" = "stock");
  check "a module with no card has no status" (Jx.field store "status" = `Null && Jx.field store "card" = `Null);
  check "a module lists its live clauses, its tests and its fault score"
    (Jx.strings stock "clauses" = [ "STK-1" ] && Jx.strings stock "tests" = [ "tests/stock/test_contract.py::test_a" ]
    && Jx.to_line (Jx.field stock "faults") = {|{"planted":2,"caught":1}|} && Jx.field store "faults" = `Null);
  check "a module has its recorded test runs" (Jx.to_line (Jx.field stock "test_runs") = {|{"runs":1,"last_secs":0.4,"last_rc":0}|});
  check "arrows name both ends" (Jx.to_line (at [ "arrows" ]) = {|[{"from":"stock","to":"store"}]|});
  check "a card has its claim time and no done time" (Jx.float_opt (nth (at [ "cards" ]) 0) "claimed" = Some 1.0 && Jx.field (nth (at [ "cards" ]) 0) "done" = `Null);
  check "a card missing from the board is open"
    (Jx.str (nth (Jx.field (Site.data { inputs with board = [] }) "cards") 0) "status" = "open");
  check "an agent has its activity" (Jx.to_line (nth (at [ "agents" ]) 0) = {|{"agent":"Bram","trunk_commits":1,"claims":1,"closed":0,"test_runs":1,"events":2,"last_seen":2.0}|});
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
    (String.sub js 0 17 = "window.P8_DATA = " && Jx.parse (String.sub js 17 (String.length js - 19)) = Ok d);
  check "a stage sees the reports of the stages before it"
    ((Stage.run ~earlier:[ Stage.run stage ] { stage with run = (fun earlier -> Stage.pass (string_of_int (List.length earlier))) }).outcome.summary = "1")

let trunk_tests () =
  check "the card and agent trailers are read from a commit message"
    (Trunk.trailers "stock: x\n\nwords\n\nCard: stock\nAgent: Bram\nClauses: STK-1" = (Some "stock", Some "Bram")
    && Trunk.trailers "design: x" = (None, None));
  check "bisect's first bad commit is found in its output"
    (Trunk.first_bad "running x\nabc123 is the first bad commit\ncommit abc123\n" = Some "abc123" && Trunk.first_bad "bisect found nothing" = None);
  let found = { Trunk.head = "h"; good = Some "g"; covered = Some 5; broke = true;
                trace = Trunk.Found { commit = "0123456789abcdef"; subject = "stock: x"; card = Some "stock"; agent = Some "Bram" } } in
  check "a traced break names the commit, the card and the agent"
    (Trunk.summary found = "5 merges since p8-good, broken by 01234567 stock: x. Card: stock. Agent: Bram");
  let j = Trunk.to_json ~project:"shop" ~t:1.0 found in
  check "a build is one event with the merges it covered and whether it broke"
    (Jx.str j "kind" = "build" && Jx.int_opt j "covered" = Some 5 && Jx.bool j "broke" && Jx.str j "first_bad" = "0123456789abcdef" && Jx.str j "card" = "stock");
  check "a clean build with no p8-good says so"
    (Trunk.summary { found with good = None; covered = None; broke = false; trace = Trunk.No_good } = "clean. No p8-good branch yet");
  let ev body = Option.get (Git.event_of_body body) in
  let facts = Db.facts ~builds:[ ev (Jx.to_line j) ] ~trunk:[] ~events:[] () in
  check "a recorded build becomes a trunk_build fact"
    (List.map Jx.to_line facts = [ {|{"fact":"trunk_build","t":1.0,"commit":"h","good":"g","covered":5,"broke":true,"trace":"found","first_bad":"0123456789abcdef","card":"stock","agent":"Bram"}|} ])

(* REG-4, REG-6: the command line knows only what the stages it is given declare. *)
let cli_tests () =
  let entry ?(options = []) ?(flags = []) name =
    { Registry.name; after = []; summary = "does " ^ name; options; flags;
      make = (fun _ -> { Stage.name; gates = false; run = (fun _ -> Stage.pass "ok") }) }
  in
  let slow = entry ~flags:[ ("slow", "build: include slow") ] "slow" in
  let stages = [ entry ~options:[ ("out-dir", "write here") ] ~flags:[ ("print", "print it") ] "hello"; slow ] in
  let has sub text = let n = String.length sub in let rec go i = i + n <= String.length text && (String.sub text i n = sub || go (i + 1)) in go 0 in
  check "a registered stage is a command"
    (match Cli.parse stages [ "hello"; "--out-dir"; "d"; "--print"; "--project"; "x" ] with
     | Ok c -> c.name = "hello" && c.options = [ ("out-dir", "d") ] && c.flags = [ "print" ] && c.project = "x"
     | Error _ -> false);
  check "a flag of one stage is read on a build" (match Cli.parse stages [ "build"; "--slow" ] with Ok c -> c.flags = [ "slow" ] | Error _ -> false);
  check "what no stage declares is refused"
    (List.for_all (fun args -> Result.is_error (Cli.parse stages args)) [ [ "deploy" ]; [ "build"; "--nope" ]; [ "hello"; "--out-dir" ]; [] ]
    && Result.is_error (Cli.parse [] [ "hello" ]));
  check "gate, mark and build are commands with no stage at all" (List.for_all (fun n -> Result.is_ok (Cli.parse [] [ n ])) [ "build"; "gate"; "mark" ]);
  let usage = Cli.usage stages in
  check "usage lists each stage, its options and its flags"
    (List.for_all (fun sub -> has sub usage)
       [ "in order: hello, slow"; "  hello    does hello"; "  --out-dir VALUE   write here"; "  --print           print it"; "  --project DIR " ]);
  check "a stage with a flag of its own name is opt-in" (Stages.opt_in slow && not (Stages.opt_in (List.hd stages)))

let () =
  clause_tests ();
  schematic_tests ();
  git_tests ();
  faults_tests ();
  book_db_cli_tests ();
  site_tests ();
  trunk_tests ();
  cli_tests ();
  if !failures > 0 then (Printf.printf "%d failed\n" !failures; exit 1)
