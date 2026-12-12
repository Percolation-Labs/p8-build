(* Each rule of the contract judgement, with a small set of facts that breaks it and one that does not. *)
open P8core
open Contract

let schematic =
  let text =
    {|{"name": "shop", "package": "shop",
       "modules": [{"id": "aspects", "layer": "aspect", "prefix": "ASP", "homes": ["tests"], "files": ["tests/stock/test_contract.py"]}, {"id": "store", "layer": "utility", "prefix": "STO"},
                   {"id": "stock", "layer": "domain", "prefix": "STK", "homes": ["shop/stock", "tests/stock"]}, {"id": "api", "layer": "domain", "prefix": "API"}],
       "arrows": [["stock", "store"], ["api", "stock"]]}|}
  in
  match Schematic.of_string ~default_name:"shop" text with Ok s -> s | Error e -> failwith e

let settings = { default_settings with cap_per_surface = 2; max_function_lines = 10; max_branches = 3; max_file_lines = 5 }
let import ?(fake = false) ?target ?(through_interface = false) name = { name; target; through_interface; fake }
let file ?(module_id = Some "stock") ?unparsed imports = { path = "shop/stock/_impl/__init__.py"; module_id; imports; unparsed }
let func ?(untyped = []) ?(return_typed = true) ?(lines = 5) ?(branches = 1) () =
  { file = "shop/stock/_impl/__init__.py"; line = 7; name = "reserve"; untyped; return_typed; lines; branches }

let nothing = { paths = []; files = []; tests = []; texts = []; functions = [] }
let said ?(settings = settings) facts = List.map message (judge schematic settings facts)
let of_files files = said { nothing with files }
let of_funcs ?settings functions = said ?settings { nothing with functions }
let test_file ?(tests = 1) test_path = { test_path; test_count = tests }
let of_tests tests = said { nothing with tests }
let of_text ?settings text_path text_lines = said ?settings { nothing with texts = [ { text_path; text_lines } ] }
let checks = ref 0
let check what got want =
  incr checks;
  if got <> want then (
    Printf.printf "FAIL %s\n  got:  %s\n  want: %s\n" what (String.concat " | " got) (String.concat " | " want);
    exit 1)

let at = "shop/stock/_impl/__init__.py"
let fn = at ^ ":7 reserve"

let arrows () =
  check "CHK-3 an import along an arrow, through the interface, is free"
    (of_files [ file [ import ~target:"store" ~through_interface:true "shop.store.interface" ] ]) [];
  check "CHK-3 an import across a missing arrow"
    (of_files [ file [ import ~target:"api" ~through_interface:true "shop.api.interface" ] ])
    [ at ^ ": imports shop.api.interface but the schematic has no arrow stock -> api" ];
  check "CHK-3 an arrow is one way"
    (of_files [ { (file [ import ~target:"stock" ~through_interface:true "shop.stock.interface" ]) with module_id = Some "store" } ])
    [ at ^ ": imports shop.stock.interface but the schematic has no arrow store -> stock" ];
  check "CHK-3 a missing arrow is reported as that alone, whatever the path"
    (of_files [ file [ import ~target:"api" "shop.api._impl" ] ])
    [ at ^ ": imports shop.api._impl but the schematic has no arrow stock -> api" ];
  check "CHK-3 an aspect needs no arrow"
    (of_files [ file [ import ~target:"aspects" ~through_interface:true "shop.aspects.interface" ] ]) [];
  check "CHK-3 a file's own module is free, behind the interface too" (of_files [ file [ import ~target:"stock" "shop.stock._impl.rows" ] ]) [];
  check "CHK-3 an import from outside the package is free" (of_files [ file [ import "json" ] ]) [];
  check "CHK-3 a file in no module is not judged for imports"
    (of_files [ file ~module_id:None [ import ~target:"api" "shop.api._impl"; import ~fake:true "fakes" ] ]) []

let interfaces () =
  check "CHK-4 reaching behind an interface"
    (of_files [ file [ import ~target:"store" "shop.store._impl" ] ])
    [ at ^ ": reaches behind the interface of store (shop.store._impl)" ];
  check "CHK-4 reaching behind the interface of an aspect"
    (of_files [ file [ import ~target:"aspects" "shop.aspects.clock" ] ])
    [ at ^ ": reaches behind the interface of aspects (shop.aspects.clock)" ]

let fakes () =
  check "CHK-5 importing a fake" (of_files [ file [ import ~fake:true "fakes.store" ] ]) [ at ^ ": imports a fake (fakes.store)" ];
  check "CHK-5 no fake, no violation" (of_files [ file [ import "fakery" ] ]) []

let cap () =
  let contract, gates = (test_file ~tests:2 "tests/stock/test_contract.py", test_file "tests/stock/test_gates.py") in
  check "CHK-6 at the cap" (of_tests [ contract ]) [];
  check "CHK-6 over the cap, counted over every test file of the module, the deepest home winning over a listing"
    (of_tests [ gates; contract; test_file ~tests:2 "tests/test_story.py"; test_file ~tests:9 "elsewhere/test_x.py" ])
    [ "tests/stock/test_contract.py, tests/stock/test_gates.py: 3 gating tests on module stock, the cap is 2. Remove or merge one." ]

let jurisdiction () =
  let of_paths ?(schematic = schematic) paths = List.map message (judge schematic settings { nothing with paths }) in
  check "CHK-21 a file in a home, a listed file under another module's home, and a hole"
    (of_paths [ "shop/stock/a.py"; "tests/stock/test_contract.py"; "tests/x.py"; "README.md" ]) [ "README.md: in no module" ];
  let s text = match Schematic.of_string ~default_name:"x" text with Ok s -> s | Error e -> failwith e in
  let two = s {|{"name":"x","package":"x","modules":[{"id":"a","layer":"domain","prefix":"A","homes":["src"],"files":["x/*.py"]},{"id":"b","layer":"domain","prefix":"B","homes":["src"]}],
                 "arrows":[],"cards":[{"id":"c","module":"a","title":"t","box":["src/*"]}]}|} in
  check "CHK-21 two owners, a pattern and a box written by hand" (of_paths ~schematic:two [ "src/m.py" ])
    [ "src/m.py: in more than one module (a and b)"; ".p8/schematic.json: module a owns by a pattern (x/*.py)"; ".p8/schematic.json: card c has a box written by hand" ];
  check "CHK-21 a schematic that names no file and no home is not judged"
    (of_paths ~schematic:(s {|{"name":"x","package":"x","modules":[{"id":"a","layer":"domain","prefix":"A"}],"arrows":[]}|}) [ "anything" ]) []

let file_lines () =
  check "CHK-13 at the cap on lines" (of_text "shop/stock/_impl/long.py" 5) [];
  check "CHK-13 a text file over the cap, whatever it holds" (of_text "docs/page.html" 6) [ "docs/page.html: 6 lines, the cap is 5. Split it." ];
  check "CHK-13 the uncapped kinds are left out" (of_text "data.json" 6 @ of_text "poetry.lock" 6 @ of_text "package-lock.json" 6) [];
  check "CHK-13 a kind is capped once it is taken off the list"
    (of_text ~settings:{ settings with uncapped_kinds = [ "lock" ] } "data.json" 6) [ "data.json: 6 lines, the cap is 5. Split it." ]

let typing () =
  check "CHK-7 typed" (of_funcs [ func () ]) [];
  check "CHK-7 untyped parameters" (of_funcs [ func ~untyped:[ "sku"; "n" ] () ]) [ fn ^ ": no type on sku, n" ];
  check "CHK-7 untyped return" (of_funcs [ func ~return_typed:false () ]) [ fn ^ ": no return type" ];
  check "CHK-7 typing is not asked for when the setting is off"
    (of_funcs ~settings:{ settings with typed = false } [ func ~untyped:[ "sku" ] ~return_typed:false () ]) []

let size () =
  check "CHK-8 at the limits" (of_funcs [ func ~lines:10 ~branches:3 () ]) [];
  check "CHK-8 too long" (of_funcs [ func ~lines:11 () ]) [ fn ^ ": 11 lines, the limit is 10" ];
  check "CHK-8 too branched" (of_funcs [ func ~branches:4 () ]) [ fn ^ ": 4 branches, the limit is 3" ]

let unparsed () =
  check "CHK-9 a file the pack could not read" (of_files [ file ~unparsed:"invalid syntax" [] ]) [ at ^ ": does not parse (invalid syntax)" ];
  check "CHK-9 a file it could read" (of_files [ file [] ]) []

let order () =
  let facts =
    { paths = []; files = [ file [ import ~fake:true "fakes" ] ]; tests = [ test_file ~tests:9 "tests/stock/test_contract.py" ];
      texts = [ { text_path = "a.md"; text_lines = 6 } ];
      functions = [ func ~untyped:[ "x" ] ~return_typed:false ~lines:99 ~branches:99 () ] }
  in
  check "CHK-2 files, then test caps, then text files, then functions; one function in a fixed order" (said facts)
    [ at ^ ": imports a fake (fakes)"; "tests/stock/test_contract.py: 9 gating tests on module stock, the cap is 2. Remove or merge one.";
      "a.md: 6 lines, the cap is 5. Split it."; fn ^ ": no type on x";
      fn ^ ": no return type"; fn ^ ": 99 lines, the limit is 10"; fn ^ ": 99 branches, the limit is 3" ];
  let rules = List.map (fun v -> v.rule) (judge schematic settings facts) in
  incr checks;
  assert (rules = [ Fake; Over_cap; File_too_long; Untyped; Untyped; Too_long; Too_branched ])

let config text = match Schematic.config_of_string text with Ok c -> settings_of_config c | Error e -> failwith e

let defaults () =
  incr checks;
  assert (config "{}" = default_settings && settings_of_config Schematic.no_config = default_settings);
  incr checks;
  assert (
    default_settings
    = { cap_per_surface = 6; typed = true; max_function_lines = 40; max_branches = 10; max_file_lines = 300; uncapped_kinds = [ "json"; "lock" ] });
  incr checks;
  assert (
    config {|{"testing": {"cap_per_surface": 3}, "quality": {"typed": false, "max_function_lines": 20, "max_branches": 0,
                 "max_file_lines": 200, "uncapped_kinds": []}}|}
    = { cap_per_surface = 3; typed = false; max_function_lines = 20; max_branches = 10; max_file_lines = 200; uncapped_kinds = [] })

let reading () =
  let read text = Result.bind (Jx.parse text) facts_of_json in
  let whole =
    {|{"ok": true, "paths": ["shop/stock/_impl/__init__.py"],
       "files": [{"path": "shop/stock/_impl/__init__.py", "module": "stock", "unparsed": null,
                  "imports": [{"name": "shop.api._impl", "target": "api", "interface": false, "fake": false},
                              {"name": "json", "target": null, "interface": false, "fake": false}]}],
       "tests": [{"path": "tests/stock/test_contract.py", "tests": 3}],
       "texts": [{"path": "README.md", "lines": 6}],
       "functions": [{"file": "shop/stock/_impl/__init__.py", "line": 7, "name": "reserve", "untyped": ["n"],
                      "return_typed": true, "lines": 5, "branches": 1}]}|}
  in
  (match read whole with
  | Error e -> failwith e
  | Ok facts ->
      check "CHK-1 facts as a pack sends them are read and judged" (said facts)
        [ at ^ ": imports shop.api._impl but the schematic has no arrow stock -> api";
          "tests/stock/test_contract.py: 3 gating tests on module stock, the cap is 2. Remove or merge one.";
          "README.md: 6 lines, the cap is 5. Split it."; fn ^ ": no type on n" ]);
  incr checks;
  assert (read {|{"paths": [], "files": [], "tests": [], "texts": [], "functions": []}|} = Ok nothing);
  incr checks;
  assert (Result.is_error (read {|{"files": [], "functions": []}|}));
  incr checks;
  assert (Result.is_error (read {|{"paths": [], "files": [], "tests": [], "texts": [], "functions": [{"file": "a.py", "name": "f"}]}|}));
  incr checks;
  assert (Result.is_error (read {|{"files": [{"path": "a.py", "imports": [{"name": "x"}]}], "paths": [], "tests": [], "texts": [], "functions": []}|}))

let outcomes () =
  incr checks;
  assert (outcome [] = Stage.pass "schematic and code agree");
  let v = { rule = Fake; where = "a.py"; what = "imports a fake (fakes)" } in
  incr checks;
  assert (outcome [ v; v ] = Stage.fail ~detail:[ "a.py: imports a fake (fakes)"; "a.py: imports a fake (fakes)" ] "2 problems")

let () =
  List.iter (fun f -> f ()) [ jurisdiction; arrows; interfaces; fakes; cap; file_lines; typing; size; unparsed; order; defaults; reading; outcomes ];
  Printf.printf "contract: %d checks pass\n" !checks
