type import = { name : string; target : string option; through_interface : bool; fake : bool }
type file = { path : string; module_id : string option; imports : import list; unparsed : string option }
type surface = { surface : string; where : string; gating_tests : int }

type func = {
  file : string;
  line : int;
  name : string;
  untyped : string list;
  return_typed : bool;
  lines : int;
  branches : int;
}

type facts = { files : file list; surfaces : surface list; functions : func list }
type settings = { cap_per_surface : int; typed : bool; max_function_lines : int; max_branches : int }

type rule =
  | Unparsed
  | Fake
  | Missing_arrow
  | Behind_interface
  | Over_cap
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

let surface_of_json j =
  let* surface = need "surface" Jx.str_opt j "surface" in
  let* where = need "surface" Jx.str_opt j "where" in
  let* gating_tests = need "surface" Jx.int_opt j "gating_tests" in
  Ok { surface; where; gating_tests }

let func_of_json j =
  let* file = need "function" Jx.str_opt j "file" in
  let* line = need "function" Jx.int_opt j "line" in
  let* name = need "function" Jx.str_opt j "name" in
  let* return_typed = need "function" bool_opt j "return_typed" in
  let* lines = need "function" Jx.int_opt j "lines" in
  let* branches = need "function" Jx.int_opt j "branches" in
  Ok { file; line; name; untyped = Jx.strings j "untyped"; return_typed; lines; branches }

let facts_of_json j =
  let* files = each file_of_json j "files" in
  let* surfaces = each surface_of_json j "surfaces" in
  let* functions = each func_of_json j "functions" in
  Ok { files; surfaces; functions }

(* ---- settings ---- *)

let default_settings = { cap_per_surface = 6; typed = true; max_function_lines = 40; max_branches = 10 }

let settings_of_config (c : Schematic.config) =
  let d = default_settings in
  let above_zero given default = match given with Some n when n > 0 -> n | _ -> default in
  { cap_per_surface = above_zero c.cap_per_surface d.cap_per_surface;
    typed = Jx.bool ~default:d.typed (Jx.field c.raw_config "quality") "typed";
    max_function_lines = above_zero c.max_function_lines d.max_function_lines;
    max_branches = above_zero c.max_branches d.max_branches }

(* ---- the rules ---- *)

let message v = v.where ^ ": " ^ v.what

let import_violations (s : Schematic.t) ~path ~from (i : import) =
  let v rule what = { rule; where = path; what } in
  let fake = if i.fake then [ v Fake (Printf.sprintf "imports a fake (%s)" i.name) ] else [] in
  let aspect id = List.exists (fun (m : Schematic.module_) -> m.id = id && m.layer = "aspect") s.modules in
  let crossing =
    match i.target with
    | None -> []
    | Some target when target = from -> []
    | Some target when (not (aspect target)) && not (List.mem (from, target) s.arrows) ->
        [ v Missing_arrow (Printf.sprintf "imports %s but the schematic has no arrow %s -> %s" i.name from target) ]
    | Some target when not i.through_interface ->
        [ v Behind_interface (Printf.sprintf "reaches behind the interface of %s (%s)" target i.name) ]
    | Some _ -> []
  in
  fake @ crossing

let file_violations s (f : file) =
  match (f.unparsed, f.module_id) with
  | Some why, _ -> [ { rule = Unparsed; where = f.path; what = Printf.sprintf "does not parse (%s)" why } ]
  | None, None -> []
  | None, Some from -> List.concat_map (import_violations s ~path:f.path ~from) f.imports

let surface_violations settings (u : surface) =
  if u.gating_tests <= settings.cap_per_surface then []
  else
    [ { rule = Over_cap; where = u.where;
        what = Printf.sprintf "%d gating tests, the cap is %d. Remove or merge one." u.gating_tests settings.cap_per_surface } ]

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
  List.concat_map (file_violations s) facts.files
  @ List.concat_map (surface_violations settings) facts.surfaces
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
