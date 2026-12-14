let claims (s : Schematic.t) = List.map (fun m -> (Jx.str m "id", Jx.strings m "homes", Jx.strings m "files")) (Jx.list s.raw "modules")
let declared s = List.exists (fun (_, homes, files) -> homes <> [] || files <> []) (claims s)
let under path home = String.starts_with ~prefix:(home ^ "/") path

let by_home claims path =
  let homes = List.concat_map (fun (id, homes, _) -> List.filter_map (fun h -> if under path h then Some (String.length h, id) else None) homes) claims in
  let deepest = List.fold_left (fun best (n, _) -> max best n) 0 homes in
  List.filter_map (fun (n, id) -> if n = deepest then Some id else None) homes

let listing claims path = List.filter_map (fun (id, _, files) -> if List.mem path files then Some id else None) claims

let owners s path =
  let claims = claims s in
  match listing claims path with [] -> by_home claims path | listed -> listed

let gated s path =
  let claims = claims s in
  match (by_home claims path, listing claims path) with id :: _, _ | [], id :: _ -> Some id | [], [] -> None

let owned s path = match owners s path with [ id ] -> Some id | _ -> None
let or_else other = function None -> other () | found -> found

(* The module behind a folder of the package: what is built in it, or will be. *)
let built s folder = owned s (folder ^ "/_impl/__init__.py")

(* The folder under the package a path lies in: the module of a schematic that owns no file yet. *)
let below_package (s : Schematic.t) path =
  match String.split_on_char '/' path with package :: id :: _ :: _ when package = s.package -> Some id | _ -> None

let is_interface path = String.ends_with ~suffix:"/interface.py" path

let module_of (s : Schematic.t) path =
  let a_group id = List.exists (fun (m : Schematic.module_) -> m.id = id && m.layer = "group") s.modules in
  if not (declared s) then below_package s path
  else
    match owned s path with
    | Some holder when is_interface path && a_group holder -> or_else (fun () -> Some holder) (built s (Filename.dirname path))
    | found -> found

let target s path =
  if not (declared s) then below_package s path
  else if is_interface path then module_of s path
  else if Filename.check_suffix path ".py" then owned s path
  else or_else (fun () -> owned s (path ^ "/__init__.py")) (built s path)

(* The files a module publishes: the interface beside each implementation home, and any it lists by path. *)
let interfaces s target =
  let _, homes, files = Option.value ~default:("", [], []) (List.find_opt (fun (id, _, _) -> id = target) (claims s)) in
  let beside suffix paths = List.filter_map (fun p -> if String.ends_with ~suffix p then Some (String.sub p 0 (String.length p - String.length suffix) ^ "/interface.py") else None) paths in
  match (beside "/_impl" homes, beside "/_impl/__init__.py" files) with
  | [], [] when not (List.exists is_interface files) -> None
  | roots, more -> Some (roots @ more @ List.filter is_interface files)

let through_interface (s : Schematic.t) path ~target =
  if List.mem "_impl" (String.split_on_char '/' path) then false
  else if not (declared s) then path = Printf.sprintf "%s/%s/interface.py" s.package target
  else match interfaces s target with None -> true | Some published -> List.mem path published
