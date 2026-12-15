(* Each rule of the contract judgement, with a small set of facts that breaks it and one that does not. *)
open P8core
open Contract

let parsed text = match Schematic.of_string ~default_name:"shop" text with Ok s -> s | Error e -> failwith e

let schematic =
  parsed
    {|{"name": "shop", "package": "shop",
       "modules": [{"id": "aspects", "layer": "aspect", "prefix": "ASP", "homes": ["tests", "shop/aspects/_impl"], "files": ["tests/stock/test_contract.py"]},
                   {"id": "store", "layer": "utility", "prefix": "STO", "homes": ["shop/store/_impl"]},
                   {"id": "stock", "layer": "domain", "prefix": "STK", "homes": ["shop/stock/_impl", "tests/stock"]},
                   {"id": "api", "layer": "domain", "prefix": "API", "homes": ["shop/api"]},
                   {"id": "app", "layer": "composition", "prefix": "APP", "files": ["shop/app.py"]},
                   {"id": "contracts", "layer": "group", "prefix": "CON", "homes": ["shop"]}],
       "arrows": [["stock", "store"], ["api", "stock"], ["app", "store"]]}|}

let config text = match Schematic.config_of_string text with Ok c -> c | Error e -> failwith e
let small = {|{"quality": {"max_function_lines": 10, "max_branches": 3, "max_file_lines": 5}}|}
let at = "shop/stock/_impl/__init__.py"
let import ?(fake = false) ?path name = { Facts.name; path; fake }
let file ?(path = at) ?unparsed imports = { (Facts.source path) with imports; unparsed }
let func ?(untyped = []) ?(return_typed = true) ?(lines = 5) ?(branches = 1) () = { Facts.line = 7; name = "reserve"; untyped; return_typed; lines; branches }
let nothing = { Facts.paths = []; texts = []; sources = []; refused = [] }
let said ?(schematic = schematic) ?(settings = small) facts = List.map message (judge schematic (config settings) facts)
let of_files sources = said { nothing with sources }
let of_funcs ?settings ?(path = at) functions = said ?settings { nothing with sources = [ { (Facts.source path) with functions } ] }
let test_file ?(tests = 1) path = { (Facts.source path) with tests }
let of_text ?settings text_path text_lines = said ?settings { nothing with texts = [ { text_path; text_lines } ] }
let checks = ref 0
let check what got want =
  incr checks;
  if got <> want then (
    Printf.printf "FAIL %s\n  got:  %s\n  want: %s\n" what (String.concat " | " got) (String.concat " | " want);
    exit 1)

let fn = at ^ ":7 reserve"

let arrows () =
  let api = import ~path:"shop/api/interface.py" "shop.api.interface" in
  check "CHK-3 an import along an arrow, through the interface, is free"
    (of_files [ file [ import ~path:"shop/store/interface.py" "shop.store.interface" ] ]) [];
  check "CHK-3 an import across a missing arrow" (of_files [ file [ api ] ])
    [ at ^ ": imports shop.api.interface but the schematic has no arrow stock -> api" ];
  check "CHK-3 an arrow is one way"
    (of_files [ file ~path:"shop/store/_impl/__init__.py" [ import ~path:"shop/stock/interface.py" "shop.stock.interface" ] ])
    [ "shop/store/_impl/__init__.py: imports shop.stock.interface but the schematic has no arrow store -> stock" ];
  check "CHK-3 an aspect needs no arrow"
    (of_files [ file [ import ~path:"shop/aspects/interface.py" "shop.aspects.interface" ] ]) [];
  check "CHK-3 a file's own module is free, behind the interface too" (of_files [ file [ import ~path:"shop/stock/_impl/rows.py" "shop.stock._impl.rows" ] ]) [];
  check "CHK-3 an import from outside the project is free" (of_files [ file [ import "json" ] ]) [];
  check "CHK-3 a file outside the package is not judged for imports" (of_files [ file ~path:"tests/stock/test_x.py" [ api; import ~fake:true "fakes" ] ]) [];
  check "CHK-24 the composition root needs an arrow too"
    (of_files [ file ~path:"shop/app.py" [ import ~path:"shop/store/_impl" "shop.store._impl"; import ~path:"shop/stock/_impl" "shop.stock._impl" ] ])
    [ "shop/app.py: imports shop.stock._impl but the schematic has no arrow app -> stock" ];
  check "CHK-24 an interface the design holds describes the module built beside it"
    (of_files [ file ~path:"shop/stock/interface.py" [ api ] ]) [ "shop/stock/interface.py: imports shop.api.interface but the schematic has no arrow stock -> api" ];
  check "CHK-27 an import of the project's own code that no module owns"
    (said ~schematic:(parsed {|{"name":"x","package":"shop","modules":[{"id":"stock","layer":"domain","prefix":"A","homes":["shop/stock"]}],"arrows":[]}|})
       { nothing with sources = [ file [ import ~path:"shop/lost.py" "shop.lost" ] ] })
    [ at ^ ": import shop.lost has no declared runtime module" ]

let interfaces () =
  check "CHK-4 reaching behind an interface"
    (of_files [ file [ import ~path:"shop/store/_impl" "shop.store._impl" ] ]) [ at ^ ": reaches behind the interface of store (shop.store._impl)" ];
  check "CHK-4 reaching behind the interface of an aspect"
    (of_files [ file [ import ~path:"shop/aspects/_impl/clock.py" "shop.aspects._impl.clock" ] ])
    [ at ^ ": reaches behind the interface of aspects (shop.aspects._impl.clock)" ];
  check "P8-22 a module with no implementation home publishes its whole home"
    (of_files [ file ~path:"shop/api/a.py" [ import ~path:"shop/stock/interface.py" "shop.stock.interface"; import ~path:"shop/api/b.py" "shop.api.b" ] ]) []

let fakes () =
  check "CHK-5 importing a fake" (of_files [ file [ import ~fake:true "fakes.store" ] ]) [ at ^ ": imports a fake (fakes.store)" ];
  check "CHK-5 no fake, no violation" (of_files [ file [ import "fakery" ] ]) []

let cap () =
  let contract, gates = (test_file ~tests:6 "tests/stock/test_contract.py", test_file "tests/stock/test_gates.py") in
  check "CHK-35 at the cap of 6" (of_files [ contract ]) [];
  check "CHK-6 over the cap, counted over every test file of the module, the deepest home winning over a listing"
    (of_files [ gates; contract; test_file ~tests:2 "tests/test_story.py"; test_file ~tests:9 "elsewhere/test_x.py" ])
    [ "tests/stock/test_contract.py, tests/stock/test_gates.py: 7 gating tests on module stock, the cap is 6. Remove or merge one." ]

let jurisdiction () =
  let of_paths ?(schematic = schematic) paths = said ~schematic { nothing with paths } in
  check "CHK-21 a file in a home, a listed file under another module's home, and a hole"
    (of_paths [ "shop/stock/_impl/a.py"; "tests/stock/test_contract.py"; "tests/x.py"; "README.md" ]) [ "README.md: in no module" ];
  let two = parsed {|{"name":"x","package":"x","modules":[{"id":"a","layer":"domain","prefix":"A","homes":["src"],"files":["x/*.py"]},{"id":"b","layer":"domain","prefix":"B","homes":["src"]}],
                 "arrows":[],"cards":[{"id":"c","module":"a","title":"t","box":["src/*"]}]}|} in
  check "CHK-21 two owners, a pattern and a box written by hand" (of_paths ~schematic:two [ "src/m.py" ])
    [ "src/m.py: in more than one module (a and b)"; ".p8/schematic.json: module a owns by a pattern (x/*.py)"; ".p8/schematic.json: card c has a box written by hand" ];
  check "CHK-21 a schematic that names no file and no home is not judged"
    (of_paths ~schematic:(parsed {|{"name":"x","package":"x","modules":[{"id":"a","layer":"domain","prefix":"A"}],"arrows":[]}|}) [ "anything" ]) []

let file_lines () =
  check "CHK-34 at the cap on lines" (of_text "shop/stock/_impl/long.py" 5) [];
  check "CHK-34 a text file over the cap, whatever it holds" (of_text "docs/page.html" 6) [ "docs/page.html: 6 lines, the cap is 5. Split it." ];
  check "CHK-34 the files a tool writes as data are left out"
    (of_text "data.json" 6 @ of_text "poetry.lock" 6 @ of_text "package-lock.json" 6 @ of_text "pnpm-lock.yaml" 6) []

let typing () =
  check "CHK-7 typed" (of_funcs [ func () ]) [];
  check "CHK-7 untyped parameters" (of_funcs [ func ~untyped:[ "sku"; "n" ] () ]) [ fn ^ ": no type on sku, n" ];
  check "CHK-7 untyped return" (of_funcs [ func ~return_typed:false () ]) [ fn ^ ": no return type" ];
  check "CHK-7 typing is not asked for when the setting is off"
    (of_funcs ~settings:{|{"quality": {"typed": false}}|} [ func ~untyped:[ "sku" ] ~return_typed:false () ]) []

let size () =
  check "CHK-8 at the limits" (of_funcs [ func ~lines:10 ~branches:3 () ]) [];
  check "CHK-8 too long" (of_funcs [ func ~lines:11 () ]) [ fn ^ ": 11 lines, the limit is 10" ];
  check "CHK-8 too branched" (of_funcs [ func ~branches:4 () ]) [ fn ^ ": 4 branches, the limit is 3" ];
  check "CHK-8 a pack's language is capped in the package, OCaml wherever it is"
    (of_funcs ~path:"tests/util.py" [ func ~lines:11 () ] @ of_funcs ~path:"lib/a.ml" [ func ~lines:11 () ]) [ "lib/a.ml:7 reserve: 11 lines, the limit is 10" ]

let unparsed () =
  check "CHK-9 a file the pack could not read" (of_files [ file ~unparsed:"invalid syntax" [] ]) [ at ^ ": does not parse (invalid syntax)" ];
  check "CHK-9 a file it could read" (of_files [ file [] ]) []

let order () =
  let source = { (file [ import ~fake:true "fakes" ]) with functions = [ func ~untyped:[ "x" ] ~return_typed:false ~lines:99 ~branches:99 () ] } in
  let facts = { nothing with sources = [ source; test_file ~tests:9 "tests/stock/test_contract.py" ]; texts = [ { text_path = "a.md"; text_lines = 6 } ];
                refused = [ ".github/workflows/x.yml: is not a workflow" ] } in
  check "CHK-2 sources, then test caps, then text files, then functions, one function in a fixed order, then workflows" (said facts)
    [ at ^ ": imports a fake (fakes)"; "tests/stock/test_contract.py: 9 gating tests on module stock, the cap is 6. Remove or merge one.";
      "a.md: 6 lines, the cap is 5. Split it."; fn ^ ": no type on x";
      fn ^ ": no return type"; fn ^ ": 99 lines, the limit is 10"; fn ^ ": 99 branches, the limit is 3"; ".github/workflows/x.yml: is not a workflow" ];
  incr checks;
  assert (List.map (fun v -> v.rule) (judge schematic (config small) facts)
          = [ Fake; Over_cap; File_too_long; Untyped; Untyped; Too_long; Too_branched; Refused_by_host ])

let settings () =
  let of_config text = settings_of_config (config text) in
  let defaults = { typed = true; max_function_lines = 40; max_branches = 10; max_file_lines = 300 } in
  (* CHK-36: a setting the project does not give takes the default of the one table, and what it gives stands. *)
  incr checks;
  assert (of_config "{}" = defaults && settings_of_config Schematic.no_config = defaults);
  incr checks;
  assert (
    of_config {|{"quality": {"typed": false, "max_function_lines": 20, "max_branches": 5, "max_file_lines": 200}}|}
    = { typed = false; max_function_lines = 20; max_branches = 5; max_file_lines = 200 });
  check "CHK-37 every setting with a value it may not take is named, not passed over"
    (said ~settings:{|{"quality": {"typed": "no", "max_branches": 0}, "verify": {"mode": "fast"}, "flow": {"agents": 0}}|} nothing)
    [ ".p8/config.json: setting verify.mode is \"fast\". It must be \"strict\" or \"surface\" or \"lucky\".";
      ".p8/config.json: setting quality.typed is \"no\". It must be true or false.";
      ".p8/config.json: setting quality.max_branches is 0. It must be a whole number above zero.";
      ".p8/config.json: setting flow.agents is 0. It must be a whole number above zero." ];
  let old = {|{"testing": {"mode": "as-you-go", "cap_per_surface": 3}, "pack": {"name": "python"}, "quality": {"typed": true}, "watchdog": {"escapes": 1}}|} in
  check "CHK-38 what is no setting, as one an older p8 had, is named on one line and is no violation" (no_settings (config old) @ said ~settings:old nothing)
    [ "note: .p8/config.json holds what is no setting, and nothing reads it: testing.mode, testing.cap_per_surface, watchdog.escapes" ]

let reading () =
  let read ?(asked = [ at ]) text = Result.bind (Jx.parse text) (Facts.of_json ~asked) in
  let entry = {|{"path": "shop/stock/_impl/__init__.py", "unparsed": null, "tests": 0, "env": ["SHOP"], "literals": [[3, "x"]],
                 "imports": [{"name": "shop.api", "path": "shop/api", "fake": false}, {"name": "json", "path": null, "fake": false}],
                 "functions": [{"line": 7, "name": "reserve", "untyped": ["n"], "return_typed": true, "lines": 5, "branches": 1}]}|} in
  (match read (Printf.sprintf {|{"files": [%s]}|} entry) with
  | Error e -> failwith e
  | Ok sources ->
      check "CHK-1 facts as a pack sends them are read and judged" (said { nothing with sources })
        [ at ^ ": imports shop.api but the schematic has no arrow stock -> api"; fn ^ ": no type on n" ]);
  let refused what text = incr checks; if Result.is_ok (read text) then failwith ("CHK-33 read all the same: " ^ what) in
  refused "a pack that says nothing of a file it was asked about" {|{"files": []}|};
  refused "no list of files" "{}";
  refused "a file with no list of functions" {|{"files": [{"path": "shop/stock/_impl/__init__.py", "tests": 0, "imports": [], "literals": []}]}|};
  refused "a function with no length" {|{"files": [{"path": "shop/stock/_impl/__init__.py", "tests": 0, "imports": [], "literals": [], "functions": [{"line": 1, "name": "f"}]}]}|}

let outcomes () =
  incr checks;
  assert (outcome [] = Stage.pass "schematic and code agree");
  let v = { rule = Fake; where = "a.py"; what = "imports a fake (fakes)" } in
  incr checks;
  assert (outcome [ v; v ] = Stage.fail ~detail:[ "a.py: imports a fake (fakes)"; "a.py: imports a fake (fakes)" ] "2 problems")

let () =
  List.iter (fun f -> f ()) [ jurisdiction; arrows; interfaces; fakes; cap; file_lines; typing; size; unparsed; order; settings; reading; outcomes ];
  Printf.printf "contract: %d checks pass\n" !checks
