type module_ = { id : string; name : string; layer : string; tier : string option; prefix : string }
type card = { card_id : string; module_id : string; title : string; box : string list }

type t = {
  name : string;
  package : string;
  about : string;
  status : string;
  tiers : string list;
  modules : module_ list;
  arrows : (string * string) list;
  cards : card list;
  raw : Jx.t;
}

type config = {
  testing_mode : string option;
  cap_per_surface : int option;
  typed : bool;
  max_function_lines : int option;
  max_branches : int option;
  pack : string option;
  raw_config : Jx.t;
}

let no_config =
  { testing_mode = None; cap_per_surface = None; typed = false; max_function_lines = None; max_branches = None;
    pack = None; raw_config = `Assoc [] }

let ( let* ) = Result.bind

let module_of_json j =
  let id = Jx.str j "id" in
  { id; name = Jx.str ~default:id j "name"; layer = Jx.str ~default:"domain" j "layer"; tier = Jx.str_opt j "tier";
    prefix = Jx.str j "prefix" }

let card_of_json j =
  { card_id = Jx.str j "id"; module_id = Jx.str j "module"; title = Jx.str j "title"; box = Jx.strings j "box" }

let arrow_of_json = function
  | `List [ `String a; `String b ] -> Ok (a, b)
  | j -> Error ("an arrow must be a pair of module ids, got " ^ Jx.to_line j)

let rec all_ok = function
  | [] -> Ok []
  | Error e :: _ -> Error e
  | Ok x :: rest -> Result.map (fun xs -> x :: xs) (all_ok rest)

let validate s =
  let known id = List.exists (fun m -> m.id = id) s.modules in
  let stray = List.filter (fun id -> not (known id)) (List.concat_map (fun (a, b) -> [ a; b ]) s.arrows) in
  let lost = List.filter (fun c -> not (known c.module_id)) s.cards in
  match (stray, lost) with
  | id :: _, _ -> Error (Printf.sprintf "an arrow names module %S, which is not drawn" id)
  | [], c :: _ -> Error (Printf.sprintf "card %S names module %S, which is not drawn" c.card_id c.module_id)
  | [], [] -> Ok s

let of_string ~default_name text =
  let* j = Result.map_error (fun m -> "schematic is not JSON: " ^ m) (Jx.parse text) in
  let* package = Option.to_result ~none:"schematic has no package" (Jx.str_opt j "package") in
  let* arrows = all_ok (List.map arrow_of_json (Jx.list j "arrows")) in
  validate
    { name = Jx.str ~default:default_name j "name"; package; about = Jx.str j "about"; status = Jx.str j "status";
      tiers = Jx.strings j "tiers"; modules = List.map module_of_json (Jx.list j "modules"); arrows;
      cards = List.map card_of_json (Jx.list j "cards"); raw = j }

let config_of_string text =
  let* j = Result.map_error (fun m -> "config is not JSON: " ^ m) (Jx.parse text) in
  let testing = Jx.field j "testing" and quality = Jx.field j "quality" in
  let pack = match Jx.field j "pack" with `String s -> Some s | p -> Jx.str_opt p "name" in
  Ok
    { testing_mode = Jx.str_opt testing "mode"; cap_per_surface = Jx.int_opt testing "cap_per_surface";
      typed = Jx.bool quality "typed"; max_function_lines = Jx.int_opt quality "max_function_lines";
      max_branches = Jx.int_opt quality "max_branches"; pack; raw_config = j }

let schematic_path root = Filename.concat (Filename.concat root ".p8") "schematic.json"
let config_path root = Filename.concat (Filename.concat root ".p8") "config.json"

let rec find_root dir =
  if Sys.file_exists (schematic_path dir) then Some dir
  else
    let up = Filename.dirname dir in
    if up = dir then None else find_root up

let load root =
  let* s = of_string ~default_name:(Filename.basename root) (Proc.read_file (schematic_path root)) in
  let* c = if Sys.file_exists (config_path root) then config_of_string (Proc.read_file (config_path root)) else Ok no_config in
  Ok (s, c)

let finished s board =
  let drawn id = List.exists (fun c -> c.card_id = id) s.cards in
  let done_ j = Jx.str_opt j "status" = Some "done" && not (drawn (Jx.str j "id")) in
  List.map (fun j -> { (card_of_json j) with title = Jx.str ~default:(Jx.str j "id") j "title" }) (List.filter done_ board)

let module_of_prefix s prefix = List.find_opt (fun m -> m.prefix = prefix) s.modules
