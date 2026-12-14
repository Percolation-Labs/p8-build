type import = { name : string; target : string option; through_interface : bool; fake : bool }
type file = { path : string; module_id : string option; imports : import list; unparsed : string option }
type test_file = { test_path : string; test_count : int }
type text = { text_path : string; text_lines : int }

type func = {
  file : string;
  line : int;
  name : string;
  untyped : string list;
  return_typed : bool;
  lines : int;
  branches : int;
}

type facts = { paths : string list; files : file list; tests : test_file list; texts : text list; functions : func list }

type settings = {
  cap_per_surface : int;
  typed : bool;
  max_function_lines : int;
  max_branches : int;
  max_file_lines : int;
  uncapped_kinds : string list;
}

type rule =
  | No_module
  | Two_modules
  | By_hand
  | Unparsed
  | Fake
  | Missing_arrow
  | Behind_interface
  | Over_cap
  | File_too_long
  | Untyped
  | Too_long
  | Too_branched

type violation = { rule : rule; where : string; what : string }

let ( let* ) = Result.bind

(* ---- reading the facts ---- *)

let need kind read j key =
  Option.to_result ~none:(Printf.sprintf "a %s in the facts has no %s: %s" kind key (Jx.to_line j)) (read j key)

let bool_opt j key = match Jx.field j key with `Bool b -> Some b | _ -> None

let rec all_ok = function
  | [] -> Ok []
  | Error e :: _ -> Error e
  | Ok x :: rest -> Result.map (fun xs -> x :: xs) (all_ok rest)

let each read j key = all_ok (List.map read (Jx.list j key))

let import_of_json j =
  let* name = need "import" Jx.str_opt j "name" in
  let* through_interface = need "import" bool_opt j "interface" in
  let* fake = need "import" bool_opt j "fake" in
  Ok { name; target = Jx.str_opt j "target"; through_interface; fake }

let file_of_json j =
  let* path = need "file" Jx.str_opt j "path" in
  let* imports = each import_of_json j "imports" in
  Ok { path; module_id = Jx.str_opt j "module"; imports; unparsed = Jx.str_opt j "unparsed" }

let test_of_json j =
  let* test_path = need "test file" Jx.str_opt j "path" in
  let* tests = need "test file" Jx.int_opt j "tests" in
  Ok { test_path; test_count = tests }

let text_of_json j =
  let* text_path = need "text file" Jx.str_opt j "path" in
  let* text_lines = need "text file" Jx.int_opt j "lines" in
  Ok { text_path; text_lines }

let func_of_json j =
  let* file = need "function" Jx.str_opt j "file" in
  let* line = need "function" Jx.int_opt j "line" in
  let* name = need "function" Jx.str_opt j "name" in
  let* return_typed = need "function" bool_opt j "return_typed" in
  let* lines = need "function" Jx.int_opt j "lines" in
  let* branches = need "function" Jx.int_opt j "branches" in
  Ok { file; line; name; untyped = Jx.strings j "untyped"; return_typed; lines; branches }

(* A list the pack does not send is not an empty list: a rule with no facts would pass everything. *)
let whole read j key =
  match Jx.field j key with `List _ -> each read j key | _ -> Error (Printf.sprintf "the facts have no list of %s, so nothing can be judged on them" key)

let facts_of_json j =
  let* paths = whole (fun p -> match p with `String s -> Ok s | _ -> Error "a path in the facts is not text") j "paths" in
  let* files = whole file_of_json j "files" in
  let* tests = whole test_of_json j "tests" in
  let* texts = whole text_of_json j "texts" in
  let* functions = whole func_of_json j "functions" in
  Ok { paths; files; tests; texts; functions }

(* ---- settings ---- *)

let default_settings =
  { cap_per_surface = 6; typed = true; max_function_lines = 40; max_branches = 10; max_file_lines = 300;
    uncapped_kinds = [ "json"; "lock" ] }

let settings_of_config (c : Schematic.config) =
  let d = default_settings in
  let quality = Jx.field c.raw_config "quality" in
  let above_zero given default = match given with Some n when n > 0 -> n | _ -> default in
  { cap_per_surface = above_zero c.cap_per_surface d.cap_per_surface;
    typed = Jx.bool ~default:d.typed quality "typed";
    max_function_lines = above_zero c.max_function_lines d.max_function_lines;
    max_branches = above_zero c.max_branches d.max_branches;
    max_file_lines = above_zero (Jx.int_opt quality "max_file_lines") d.max_file_lines;
    uncapped_kinds = (match Jx.field quality "uncapped_kinds" with `List _ -> Jx.strings quality "uncapped_kinds" | _ -> d.uncapped_kinds) }

(* ---- the rules ---- *)

let message v = v.where ^ ": " ^ v.what

let import_violations (s : Schematic.t) ~path ~from (i : import) =
  let v rule what = { rule; where = path; what } in
  let fake = if i.fake then [ v Fake (Printf.sprintf "imports a fake (%s)" i.name) ] else [] in
  let layer id l = List.exists (fun (m : Schematic.module_) -> m.id = id && m.layer = l) s.modules in
  let aspect id = layer id "aspect" in
  let crossing =
    match i.target with
    | None -> []
    | Some target when target = from -> []
    | Some target when (not (aspect target)) && not (List.mem (from, target) s.arrows) ->
        [ v Missing_arrow (Printf.sprintf "imports %s but the schematic has no arrow %s -> %s" i.name from target) ]
    | Some target when (not (layer from "composition")) && not i.through_interface ->
        [ v Behind_interface (Printf.sprintf "reaches behind the interface of %s (%s)" target i.name) ]
    | Some _ -> []
  in
  fake @ crossing

let file_violations s (f : file) =
  match (f.unparsed, f.module_id) with
  | Some why, _ -> [ { rule = Unparsed; where = f.path; what = Printf.sprintf "does not parse (%s)" why } ]
  | None, None -> []
  | None, Some from -> List.concat_map (import_violations s ~path:f.path ~from) f.imports

let under path home = String.starts_with ~prefix:(home ^ "/") path

(* What the schematic says each module owns: its id, its home folders and the files it lists by their path. *)
let claims (s : Schematic.t) = List.map (fun m -> (Jx.str m "id", Jx.strings m "homes", Jx.strings m "files")) (Jx.list s.raw "modules")

let by_home claims path =
  let homes = List.concat_map (fun (id, homes, _) -> List.filter_map (fun h -> if under path h then Some (String.length h, id) else None) homes) claims in
  let deepest = List.fold_left (fun best (n, _) -> max best n) 0 homes in
  List.filter_map (fun (n, id) -> if n = deepest then Some id else None) homes

let listing claims path = List.filter_map (fun (id, _, files) -> if List.mem path files then Some id else None) claims

let gated_module s path =
  match (by_home (claims s) path, listing (claims s) path) with id :: _, _ | [], id :: _ -> Some id | [], [] -> None

(* Jurisdiction: every judged file has one module, a listing winning over a home, and nothing is written as a pattern. *)
let jurisdiction_violations (s : Schematic.t) paths =
  let claims = claims s and plan = ".p8/schematic.json" in
  let of_path path =
    match (match listing claims path with [] -> by_home claims path | listed -> listed) with
    | [] -> [ { rule = No_module; where = path; what = "in no module" } ]
    | [ _ ] -> []
    | many -> [ { rule = Two_modules; where = path; what = Printf.sprintf "in more than one module (%s)" (String.concat " and " many) } ]
  in
  let pattern w = String.exists (fun ch -> String.contains "*?[" ch) w in
  let patterns (id, homes, files) =
    List.filter_map (fun w -> if pattern w then Some { rule = By_hand; where = plan; what = Printf.sprintf "module %s owns by a pattern (%s)" id w } else None) (files @ homes)
  in
  let boxed c = if Jx.field c "box" = `Null then None else Some { rule = By_hand; where = plan; what = Printf.sprintf "card %s has a box written by hand" (Jx.str c "id") } in
  if List.for_all (fun (_, homes, files) -> homes = [] && files = []) claims then []
  else List.concat_map of_path paths @ List.concat_map patterns claims @ List.filter_map boxed (Jx.list s.raw "cards")

let cap_violations s settings tests =
  let gated = List.filter_map (fun t -> Option.map (fun id -> (id, t)) (gated_module s t.test_path)) tests in
  let over id =
    let held = List.filter_map (fun (m, t) -> if m = id then Some t else None) gated in
    let n = List.fold_left (fun sum t -> sum + t.test_count) 0 held in
    if n <= settings.cap_per_surface then []
    else
      [ { rule = Over_cap; where = String.concat ", " (List.sort compare (List.map (fun t -> t.test_path) held));
          what = Printf.sprintf "%d gating tests on module %s, the cap is %d. Remove or merge one." n id settings.cap_per_surface } ]
  in
  List.concat_map over (List.sort_uniq compare (List.map fst gated))

let kind_endings = [ ("json", [ ".json" ]); ("lock", [ ".lock"; "-lock.json"; "-lock.yaml" ]) ]

let text_violations settings (t : text) =
  let endings = List.concat_map (fun kind -> Option.value ~default:[] (List.assoc_opt kind kind_endings)) settings.uncapped_kinds in
  if t.text_lines <= settings.max_file_lines || List.exists (fun e -> String.ends_with ~suffix:e t.text_path) endings then []
  else [ { rule = File_too_long; where = t.text_path; what = Printf.sprintf "%d lines, the cap is %d. Split it." t.text_lines settings.max_file_lines } ]

let func_violations settings (f : func) =
  let where = Printf.sprintf "%s:%d %s" f.file f.line f.name in
  let when_ broken rule what = if broken then [ { rule; where; what } ] else [] in
  when_ (settings.typed && f.untyped <> []) Untyped ("no type on " ^ String.concat ", " f.untyped)
  @ when_ (settings.typed && not f.return_typed) Untyped "no return type"
  @ when_ (f.lines > settings.max_function_lines) Too_long
      (Printf.sprintf "%d lines, the limit is %d" f.lines settings.max_function_lines)
  @ when_ (f.branches > settings.max_branches) Too_branched
      (Printf.sprintf "%d branches, the limit is %d" f.branches settings.max_branches)

let judge s settings facts =
  jurisdiction_violations s facts.paths
  @ List.concat_map (file_violations s) facts.files
  @ cap_violations s settings facts.tests
  @ List.concat_map (text_violations settings) facts.texts
  @ List.concat_map (func_violations settings) facts.functions

let outcome = function
  | [] -> Stage.pass "schematic and code agree"
  | violations ->
      Stage.fail ~detail:(List.map message violations) (Printf.sprintf "%d problems" (List.length violations))

(* ---- for a stage ---- *)

let check (p : Project.t) pack =
  let request = Pack.request ~verb:"facts" ~root:p.root ~repo:p.repo p.schematic p.config in
  match Result.bind (Pack.call pack ~verb:"facts" request) facts_of_json with
  | Error why -> Stage.fail why
  | Ok facts -> outcome (judge p.schematic (settings_of_config p.config) facts)
