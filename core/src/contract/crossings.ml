module Things = Map.Make (String)

let things (s : Schematic.t) = Jx.list s.raw "things"
let edges (s : Schematic.t) = Jx.list s.raw "edges"
let kinds = [ "type"; "ref"; "file"; "setting"; "env"; "command" ]
let does = [ "read"; "write"; "run" ]
let kind_of thing = List.hd (String.split_on_char ' ' thing)

(* ---- the drawing itself ---- *)

let edge_problem ~is_module ~is_thing e =
  let from = Jx.str e "from" and to_ = Jx.str e "to" in
  let says what = Some (Printf.sprintf "edge %s -> %s%s" from to_ what) in
  if not (is_module from) then says (Printf.sprintf " starts from %s, which is not a module" from)
  else
    match Jx.str_opt e "carries" with
    | Some carried when is_module to_ && is_thing carried && kind_of carried = "type" -> None
    | Some carried -> says (Printf.sprintf " carries %s: a flow goes to a module and carries a drawn type" carried)
    | None when is_thing to_ && List.mem (Jx.str e "does") does -> None
    | None -> says (": an edge goes to a drawn thing and does one of " ^ String.concat ", " does)

let drawing (s : Schematic.t) =
  let is_module id = List.exists (fun (m : Schematic.module_) -> m.id = id) s.modules in
  let ids = List.map (fun t -> Jx.str t "id") (things s) in
  let twice = List.sort_uniq compare (List.filter (fun id -> List.length (List.filter (( = ) id) ids) > 1) ids) in
  let odd t =
    if List.mem (kind_of (Jx.str t "id")) kinds && is_module (Jx.str t "owner") then None
    else Some (Printf.sprintf "thing %s needs an id \"<kind> <name>\" with a kind of %s, and an owner that is a module" (Jx.str t "id") (String.concat ", " kinds))
  in
  List.map (Printf.sprintf "thing %s is drawn twice") twice
  @ List.filter_map odd (things s)
  @ List.filter_map (edge_problem ~is_module ~is_thing:(fun id -> List.mem id ids)) (edges s)

(* ---- what one source names ---- *)

let is_word c = match c with 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '-' | '.' -> true | _ -> false

(* Every ref a text names as refs/heads/<name> or refs/remotes/origin/<name>. *)
let refs_in text =
  let n = String.length text in
  let name_after prefix i =
    let from = i + String.length prefix in
    if from > n || String.sub text i (String.length prefix) <> prefix then None
    else
      let rec stop j = if j < n && is_word text.[j] then stop (j + 1) else j in
      if stop from > from then Some (String.sub text from (stop from - from)) else None
  in
  let rec go i =
    match String.index_from_opt text i 'r' with
    | None -> []
    | Some i -> List.filter_map (fun prefix -> name_after prefix i) [ "refs/heads/"; "refs/remotes/origin/" ] @ go (i + 1)
  in
  go 0

(* The .json or .jsonl file a literal is the name or the path of, less the dot of a hidden one. *)
let file_of text =
  let name = match String.rindex_opt text '/' with Some i -> String.sub text (i + 1) (String.length text - i - 1) | None -> text in
  let name = if String.starts_with ~prefix:"." name then String.sub name 1 (String.length name - 1) else name in
  let stem = String.concat "" (List.filteri (fun i _ -> i = 0) (String.split_on_char '.' name)) in
  if String.for_all is_word name && stem <> "" && stem.[0] <> '-' && List.mem (Filename.extension name) [ ".json"; ".jsonl" ] && not (String.contains text '\n')
  then Some name
  else None

(* A setting is named by its key, or by its section and then its name apart: on one line, or in OCaml, which reads a
   section once, at most ten lines after it. *)
let names_setting (source : Facts.source) key =
  let literals = source.literals and window = if Filename.check_suffix source.path ".ml" then 10 else 0 in
  let lines_of text = List.filter_map (fun (l : Ocaml_text.literal) -> if l.text = text then Some l.line else None) literals in
  let apart = match String.index_opt key '.' with
    | None -> false
    | Some i ->
        let sections = lines_of (String.sub key 0 i) and names = lines_of (String.sub key (i + 1) (String.length key - i - 1)) in
        List.exists (fun n -> List.exists (fun m -> n >= m && n - m <= window) sections) names
  in
  apart || lines_of key <> []

(* A bare literal that is the name of a ref the project names elsewhere in full counts as that ref when the name is
   not a plain word, as p8-good is and main is not. *)
let named ~settings ~commands ~refs (source : Facts.source) =
  let texts = List.sort_uniq compare (List.map (fun (l : Ocaml_text.literal) -> l.text) source.literals) in
  let letter c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') in
  let of_text t =
    List.map (( ^ ) "ref ") (refs_in t)
    @ Option.to_list (Option.map (( ^ ) "file ") (file_of t))
    @ (if List.mem t refs && not (String.for_all letter t) then [ "ref " ^ t ] else [])
    @ List.filter_map (fun c -> if t = c || String.ends_with ~suffix:("/" ^ c) t then Some ("command " ^ c) else None) commands
  in
  List.sort_uniq compare
    (List.concat_map of_text texts @ List.map (( ^ ) "env ") source.env
    @ List.filter_map (fun k -> if names_setting source k then Some ("setting " ^ k) else None) settings)

(* ---- the crossings ---- *)

let a_test path = List.exists (fun part -> part = "test" || part = "tests") (String.split_on_char '/' path) || String.starts_with ~prefix:"test_" (Filename.basename path)

(* Each thing the sources name, with each module that names it and the first file of it that does. *)
let touched s ~settings (sources : Facts.source list) =
  let prefix = "command " in
  let commands = List.filter_map (fun t -> let id = Jx.str t "id" in if String.starts_with ~prefix id then Some (String.sub id 8 (String.length id - 8)) else None) (things s) in
  let refs = List.sort_uniq compare (List.concat_map (fun (f : Facts.source) -> List.concat_map (fun (l : Ocaml_text.literal) -> refs_in l.text) f.literals) sources) in
  let add id path known thing = Things.update thing (fun by ->
      let by = Option.value ~default:[] by in
      Some (if List.mem_assoc id by then by else (id, path) :: by)) known
  in
  List.fold_left
    (fun known (f : Facts.source) ->
      match Ownership.owners s f.path with
      | [ id ] -> List.fold_left (add id f.path) known (named ~settings ~commands ~refs f)
      | _ -> known)
    Things.empty sources

let undrawn s ~settings sources =
  let owners = List.map (fun t -> (Jx.str t "id", Jx.str t "owner")) (things s) in
  let joined = List.filter_map (fun e -> Option.map (fun _ -> (Jx.str e "from", Jx.str e "to")) (Jx.str_opt e "does")) (edges s) in
  let crossing (thing, by) =
    let by = List.sort compare by in
    match List.assoc_opt thing owners with
    | Some owner ->
        List.filter_map
          (fun (id, path) ->
            if id = owner || List.mem (id, thing) joined then None
            else Some (path, Printf.sprintf "the module %s touches %s, which %s owns, with no edge. Draw {\"from\": \"%s\", \"to\": \"%s\", \"does\": \"read|write|run\"}" id thing owner id thing))
          by
    | None when List.length by > 1 ->
        [ (snd (List.hd by), Printf.sprintf "%s is touched by the modules %s and is not drawn. Draw it in things with one owner, and an edge from each other module that touches it"
              thing (String.concat ", " (List.map fst by))) ]
    | None -> []
  in
  List.concat_map crossing (Things.bindings (touched s ~settings (List.filter (fun (f : Facts.source) -> not (a_test f.path)) sources)))
