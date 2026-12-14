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

let () =
  schematic_tests ();
  finish ()
