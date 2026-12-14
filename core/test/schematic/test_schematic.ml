(* The schematic and the settings, read from text. *)
open P8core
open Support

let schematic_tests () =
  (match Schematic.of_string ~default_name:"x" schematic_text with
  | Error e -> check ("the schematic parses: " ^ e) false
  | Ok s ->
      check "name, package and arrows are read" (s.name = "shop" && s.package = "shop" && s.arrows = [ ("stock", "store") ]);
      check "modules keep their order and a null tier is none"
        (List.map (fun (m : Schematic.module_) -> (m.id, m.tier)) s.modules = [ ("store", Some "data"); ("stock", None) ]);
      check "a card has its box" (List.map (fun (c : Schematic.card) -> c.box) s.cards = [ [ "shop/stock/_impl/*" ] ]);
      check "a prefix finds its module" (Option.map (fun (m : Schematic.module_) -> m.id) (Schematic.module_of_prefix s "STK") = Some "stock");
      let board = List.map (fun t -> Result.get_ok (Jx.parse t)) [ {|{"id":"stock","module":"stock","status":"done"}|}; {|{"id":"rows","module":"store","title":"Rows","status":"done"}|}; {|{"id":"next","module":"store","status":"open"}|} ] in
      check "SCH-2 the finished cards are the done ones of the board that are no longer drawn"
        (List.map (fun (c : Schematic.card) -> (c.card_id, c.module_id, c.title)) (Schematic.finished s board) = [ ("rows", "store", "Rows") ]));
  let bad text = Result.is_error (Schematic.of_string ~default_name:"x" text) in
  check "the name defaults to the folder"
    (match Schematic.of_string ~default_name:"folder" {|{"package": "p"}|} with Ok s -> s.name = "folder" | Error _ -> false);
  check "no package is an error" (bad {|{"name": "x"}|});
  check "an arrow to a module that is not drawn is an error" (bad {|{"package": "p", "modules": [{"id": "a"}], "arrows": [["a", "b"]]}|});
  check "text that is not JSON is an error" (bad "{");
  match Schematic.config_of_string {|{"testing": {"mode": "after-interfaces", "cap_per_surface": 6}, "quality": {"typed": true, "max_branches": 10}}|} with
  | Ok c -> check "the settings are read" (c.cap_per_surface = Some 6 && c.typed && c.max_branches = Some 10 && c.max_function_lines = None && c.pack = None)
  | Error e -> check ("the settings parse: " ^ e) false

(* CORE-40: the table of settings is whole, and a value outside the choices is refused. *)
let settings_tests () =
  let setting key = List.find (fun (s : Settings.t) -> s.key = key) Settings.all in
  let set key json = match Schematic.config_of_string json with Ok c -> Settings.value c (setting key) | Error e -> Error e in
  check "CORE-40 every setting has a default it may take, and the words a person reads"
    (List.length Settings.all > 20
    && List.for_all (fun (s : Settings.t) -> Result.is_ok (Settings.value Schematic.no_config s) && s.means <> "" && s.enforced <> "") Settings.all);
  check "CORE-40 what the project set stands before the default"
    (set "flow.agents" {|{"flow": {"agents": 3}}|} = Ok (`Int 3) && set "delivery.merge" {|{"delivery": {"merge": "merge"}}|} = Ok (`String "merge"));
  check "CORE-40 a value the setting may not take is refused with what it may be"
    (set "delivery.merge" {|{"delivery": {"merge": "squash"}}|} = Error {|setting delivery.merge is "squash". It must be "rebase" or "merge".|}
    && List.for_all Result.is_error
         [ set "flow.agents" {|{"flow": {"agents": 0}}|}; set "quality.uncapped_kinds" {|{"quality": {"uncapped_kinds": ["md"]}}|};
           set "verify.commands" {|{"verify": {"commands": [" "]}}|}; set "verify.on_commit" {|{"verify": {"on_commit": 1}}|} ])

let () =
  schematic_tests ();
  settings_tests ();
  finish ()
