type settings = {
  cap_per_surface : int;
  typed : bool;
  max_function_lines : int;
  max_branches : int;
  max_file_lines : int;
  uncapped_kinds : string list;
}

type rule =
  | Nothing_judged
  | Bad_setting
  | No_module
  | Two_modules
  | By_hand
  | Unparsed
  | Fake
  | Undeclared
  | Missing_arrow
  | Behind_interface
  | Undrawn
  | Over_cap
  | File_too_long
  | Untyped
  | Too_long
  | Too_branched
  | Refused_by_host

type violation = { rule : rule; where : string; what : string }

let ( let* ) = Result.bind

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

let kind_endings = [ ("json", [ ".json" ]); ("lock", [ ".lock"; "-lock.json"; "-lock.yaml" ]) ]

(* What each setting of the check may be, in words and as a test. *)
let choices =
  let whole = ("a whole number above zero", function `Int n -> n > 0 | _ -> false) in
  let kind = function `String k -> List.mem_assoc k kind_endings | _ -> false in
  [ ("testing", "cap_per_surface", whole); ("quality", "typed", ("true or false", function `Bool _ -> true | _ -> false));
    ("quality", "max_function_lines", whole); ("quality", "max_branches", whole); ("quality", "max_file_lines", whole);
    ("quality", "uncapped_kinds", ("a list of kinds of file, each one of: " ^ String.concat ", " (List.map fst kind_endings), function `List ks -> List.for_all kind ks | _ -> false)) ]

(* A setting given a value it may not take. The default stands in for it above, so the check must say it. *)
let bad_settings (c : Schematic.config) =
  let judged (group, name, (must_be, good)) =
    let v = Jx.field (Jx.field c.raw_config group) name in
    if v = `Null || good v then None
    else Some { rule = Bad_setting; where = ".p8/config.json"; what = Printf.sprintf "setting %s.%s is %s. It must be %s." group name (Jx.to_line v) must_be }
  in
  List.filter_map judged choices

(* ---- the rules ---- *)

let message v = if v.where = "" then v.what else v.where ^ ": " ^ v.what

let in_package (s : Schematic.t) path = String.starts_with ~prefix:(s.package ^ "/") path

let import_violations (s : Schematic.t) ~path ~from (i : Facts.import) =
  let v rule what = { rule; where = path; what } in
  let layer id l = List.exists (fun (m : Schematic.module_) -> m.id = id && m.layer = l) s.modules in
  let fake = if i.fake then [ v Fake (Printf.sprintf "imports a fake (%s)" i.name) ] else [] in
  let crossing named =
    match Ownership.target s named with
    | None -> [ v Undeclared (Printf.sprintf "import %s has no declared runtime module" i.name) ]
    | Some target when target = from -> []
    | Some target when (not (layer target "aspect")) && not (List.mem (from, target) s.arrows) ->
        [ v Missing_arrow (Printf.sprintf "imports %s but the schematic has no arrow %s -> %s" i.name from target) ]
    | Some target when (not (layer from "composition")) && not (Ownership.through_interface s named ~target) ->
        [ v Behind_interface (Printf.sprintf "reaches behind the interface of %s (%s)" target i.name) ]
    | Some _ -> []
  in
  fake @ Option.fold ~none:[] ~some:crossing i.path

let source_violations s (f : Facts.source) =
  match (f.unparsed, Ownership.module_of s f.path) with
  | _ when not (in_package s f.path) -> []
  | Some why, _ -> [ { rule = Unparsed; where = f.path; what = Printf.sprintf "does not parse (%s)" why } ]
  | None, None -> []
  | None, Some from -> List.concat_map (import_violations s ~path:f.path ~from) f.imports

(* Jurisdiction: every judged file has one module, a listing winning over a home, and nothing is written as a pattern. *)
let plan = ".p8/schematic.json"

let jurisdiction_violations (s : Schematic.t) paths =
  let claims = Ownership.claims s in
  let of_path path =
    match Ownership.owners s path with
    | [] -> [ { rule = No_module; where = path; what = "in no module" } ]
    | [ _ ] -> []
    | many -> [ { rule = Two_modules; where = path; what = Printf.sprintf "in more than one module (%s)" (String.concat " and " many) } ]
  in
  let pattern w = String.exists (fun ch -> String.contains "*?[" ch) w in
  let patterns (id, homes, files) =
    List.filter_map (fun w -> if pattern w then Some { rule = By_hand; where = plan; what = Printf.sprintf "module %s owns by a pattern (%s)" id w } else None) (files @ homes)
  in
  let boxed c = if Jx.field c "box" = `Null then None else Some { rule = By_hand; where = plan; what = Printf.sprintf "card %s has a box written by hand" (Jx.str c "id") } in
  if not (Ownership.declared s) then []
  else List.concat_map of_path paths @ List.concat_map patterns claims @ List.filter_map boxed (Jx.list s.raw "cards")

let cap_violations s settings (sources : Facts.source list) =
  let tests = List.filter (fun (f : Facts.source) -> f.tests > 0) sources in
  let gated = List.filter_map (fun (t : Facts.source) -> Option.map (fun id -> (id, t)) (Ownership.gated s t.path)) tests in
  let over id =
    let held = List.filter_map (fun (m, t) -> if m = id then Some t else None) gated in
    let n = List.fold_left (fun sum t -> sum + (t : Facts.source).tests) 0 held in
    if n <= settings.cap_per_surface then []
    else
      [ { rule = Over_cap; where = String.concat ", " (List.sort compare (List.map (fun (t : Facts.source) -> t.path) held));
          what = Printf.sprintf "%d gating tests on module %s, the cap is %d. Remove or merge one." n id settings.cap_per_surface } ]
  in
  List.concat_map over (List.sort_uniq compare (List.map fst gated))

let text_violations settings (t : Facts.text) =
  let endings = List.concat_map (fun kind -> Option.value ~default:[] (List.assoc_opt kind kind_endings)) settings.uncapped_kinds in
  if t.text_lines <= settings.max_file_lines || List.exists (fun e -> String.ends_with ~suffix:e t.text_path) endings then []
  else [ { rule = File_too_long; where = t.text_path; what = Printf.sprintf "%d lines, the cap is %d. Split it." t.text_lines settings.max_file_lines } ]

let func_violations settings path (f : Facts.func) =
  let where = Printf.sprintf "%s:%d %s" path f.line f.name in
  let when_ broken rule what = if broken then [ { rule; where; what } ] else [] in
  when_ (settings.typed && f.untyped <> []) Untyped ("no type on " ^ String.concat ", " f.untyped)
  @ when_ (settings.typed && not f.return_typed) Untyped "no return type"
  @ when_ (f.lines > settings.max_function_lines) Too_long
      (Printf.sprintf "%d lines, the limit is %d" f.lines settings.max_function_lines)
  @ when_ (f.branches > settings.max_branches) Too_branched
      (Printf.sprintf "%d branches, the limit is %d" f.branches settings.max_branches)

(* A pack's language is capped in the package it builds, never in its tests or scripts. OCaml is capped wherever it is. *)
let built_violations s settings (f : Facts.source) =
  if in_package s f.path || Filename.check_suffix f.path ".ml" then List.concat_map (func_violations settings f.path) f.functions else []

let crossing_violations (s : Schematic.t) settings_known (sources : Facts.source list) =
  List.map (fun what -> { rule = Undrawn; where = plan; what }) (Crossings.drawing s)
  @ List.map (fun (where, what) -> { rule = Undrawn; where; what }) (Crossings.undrawn s ~settings:settings_known sources)

(* Every setting a source could name: those the settings file of the project holds and those the schematic draws. *)
let settings_known (s : Schematic.t) (c : Schematic.config) =
  let keys = function `Assoc fields -> List.map fst fields | _ -> [] in
  let given = List.concat_map (fun group -> List.map (fun name -> group ^ "." ^ name) (keys (Jx.field c.raw_config group))) (keys c.raw_config) in
  let drawn = List.filter_map (fun t -> match String.split_on_char ' ' (Jx.str t "id") with [ "setting"; key ] -> Some key | _ -> None) (Jx.list s.raw "things") in
  List.sort_uniq compare (given @ drawn)

let caps s settings (facts : Facts.t) =
  List.concat_map (text_violations settings) facts.texts @ List.concat_map (built_violations s settings) facts.sources

let judge s config (facts : Facts.t) =
  let settings = settings_of_config config in
  bad_settings config
  @ jurisdiction_violations s facts.paths
  @ List.concat_map (source_violations s) facts.sources
  @ crossing_violations s (settings_known s config) facts.sources
  @ cap_violations s settings facts.sources
  @ caps s settings facts
  @ List.map (fun line -> { rule = Refused_by_host; where = ""; what = line }) facts.refused

(* ---- for a stage ---- *)

type answer = { violations : violation list; notes : string list }

(* Git answers for whatever repository its environment names. A check over another repository's files, or over none,
   judged nothing here, so it fails and never says that schematic and code agree. *)
let judged_nothing (p : Project.t) paths =
  let ambient = match Sys.getenv_opt "GIT_DIR" with
    | Some dir when dir <> "" -> Printf.sprintf " GIT_DIR is set to %s, so Git answered for that repository. Judge the project's own: p8 check -C %s" dir p.root
    | _ -> ""
  in
  { rule = Nothing_judged; where = p.root;
    what = Printf.sprintf "p8 check judged no file of the project: Git listed %d files there, and not its %s.%s" (List.length paths) plan ambient }

let a_hole = "p8: a file in no module is a hole in the schematic, whether a commit holds it or it is new in the folder, because no \
   card can commit it. Move it into a module's folder, or ask for a module to own it: p8 need .p8/schematic.json \
   --agent <you> --why \"...\". If it is not the project's, delete it or name it in .gitignore."

(* One line for each card with files open: the check reads the shared folder and not a copy in a scratch space. *)
let unread (p : Project.t) =
  let folder = Filename.concat p.git_dir "p8/scratch" in
  let names = try List.sort compare (Array.to_list (Sys.readdir folder)) with Sys_error _ -> [] in
  let held name = match Jx.parse (Proc.read_file (Filename.concat folder name)) with Ok (`Assoc files) -> List.length files | _ -> 0 in
  let line name =
    let card = Filename.remove_extension name in
    match held name with
    | 0 -> None
    | n -> Some (Printf.sprintf "not read: %d files the card %s has open. Judge them with: p8 try %s --agent <you> -- p8 check" n card card)
  in
  List.filter_map line (List.filter (fun n -> Filename.check_suffix n ".json") names)

let check ?pack (p : Project.t) =
  let* paths = Facts.listed p in
  if not (List.mem plan paths) then Ok { violations = [ judged_nothing p paths ]; notes = [] }
  else
    let* facts = Facts.gather ?pack p ~folder:p.root paths in
    let refused, unjudged = Facts.workflows p paths in
    let violations = judge p.schematic p.config { facts with refused } in
    let holes = if List.exists (fun v -> v.rule = No_module) violations then [ a_hole ] else [] in
    Ok { violations; notes = unjudged @ unread p @ holes }

let check_caps ?pack (p : Project.t) ~folder paths =
  let* facts = Facts.gather ?pack p ~folder paths in
  Ok { violations = caps p.schematic (settings_of_config p.config) facts; notes = [] }

let outcome = function
  | [] -> Stage.pass "schematic and code agree"
  | violations -> Stage.fail ~detail:(List.map message violations) (Printf.sprintf "%d problems" (List.length violations))
