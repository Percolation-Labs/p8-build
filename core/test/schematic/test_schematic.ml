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
  match Schematic.config_of_string {|{"quality": {"typed": false, "max_branches": 12}, "pack": "ocaml"}|} with
  | Ok c -> check "the settings are read" (Settings.read c "quality.typed" = `Bool false && Settings.number c "quality.max_branches" = 12 && c.pack = Some "ocaml")
  | Error e -> check ("the settings parse: " ^ e) false

(* CORE-40: the table of settings is whole, and a value outside the choices is refused. *)
let settings_tests () =
  let setting key = List.find (fun (s : Settings.t) -> s.key = key) Settings.all in
  let set key json = match Schematic.config_of_string json with Ok c -> Settings.value c (setting key) | Error e -> Error e in
  check "CORE-40 every setting has a default it may take, and the words a person reads"
    (List.length Settings.all = 9
    && List.for_all (fun (s : Settings.t) -> Result.is_ok (Settings.value Schematic.no_config s) && s.means <> "" && s.enforced <> "") Settings.all);
  check "CORE-40 what the project set stands before the default"
    (set "flow.agents" {|{"flow": {"agents": 3}}|} = Ok (`Int 3) && set "delivery.pull_requests" {|{"delivery": {"pull_requests": false}}|} = Ok (`Bool false));
  check "CORE-40 a value the setting may not take is refused with what it may be"
    (set "delivery.pull_requests" {|{"delivery": {"pull_requests": "yes"}}|} = Error {|setting delivery.pull_requests is "yes". It must be true or false.|}
    && List.for_all Result.is_error
         [ set "flow.agents" {|{"flow": {"agents": 0}}|}; set "flow.quiet_minutes" {|{"flow": {"quiet_minutes": "ten"}}|};
           set "flow.card_minutes" {|{"flow": {"card_minutes": [" "]}}|}; set "quality.typed" {|{"quality": {"typed": 1}}|} ])

let () =
  schematic_tests ();
  settings_tests ();
  finish ()
