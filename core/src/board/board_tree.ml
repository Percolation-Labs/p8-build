type mode = Regular | Executable | Symlink
type kind = Blob of mode | Tree
type entry = { name : string; kind : kind; hash : string }
type change = Put of string | Remove
type edit = { path : string; change : change }
type folder = { name : string; was : string option; edits : edit list }
type level = { entries : entry list; folders : folder list }

module Names = Map.Make (String)

(* What the edits of one folder say about one name in it: a change to the file of that name, or edits inside it. *)
type reach = File of change | Inside of edit list

let split (path : string) : string * string option =
  match String.index_opt path '/' with
  | None -> (path, None)
  | Some at -> (String.sub path 0 at, Some (String.sub path (at + 1) (String.length path - at - 1)))

(* A file named directly wins over edits below the same name, and the first change to one file is the one taken. *)
let joined (e : edit) (had : reach option) : reach option =
  match (split e.path, had) with
  | _, Some (File c) -> Some (File c)
  | (_, None), _ -> Some (File e.change)
  | (_, Some rest), Some (Inside under) -> Some (Inside ({ e with path = rest } :: under))
  | (_, Some rest), None -> Some (Inside [ { e with path = rest } ])

let gather (edits : edit list) : reach Names.t =
  List.fold_left (fun by (e : edit) -> Names.update (fst (split e.path)) (joined e) by) Names.empty edits

let subtree (held : entry list) (name : string) : string option =
  List.find_map (fun (e : entry) -> if e.name = name && e.kind = Tree then Some e.hash else None) held

let level (held : entry list) (edits : edit list) : level =
  let by = gather edits in
  let kept = List.filter (fun (e : entry) -> not (Names.mem e.name by)) held in
  let step name reach (files, folders) =
    match reach with
    | File (Put hash) -> ({ name; kind = Blob Regular; hash } :: files, folders)
    | File Remove -> (files, folders)
    | Inside under -> (files, { name; was = subtree held name; edits = List.rev under } :: folders)
  in
  let files, folders = Names.fold step by (kept, []) in
  { entries = List.sort (fun (a : entry) b -> compare a.name b.name) files; folders = List.rev folders }

let mode_of (mode : string) : (kind, string) result =
  match mode with
  | "100644" -> Ok (Blob Regular)
  | "100755" -> Ok (Blob Executable)
  | "120000" -> Ok (Blob Symlink)
  | "040000" -> Ok Tree
  | other -> Error (Printf.sprintf "a tree entry of mode %s, which the board never holds" other)

let mode_to (kind : kind) : string =
  match kind with Blob Regular -> "100644" | Blob Executable -> "100755" | Blob Symlink -> "120000" | Tree -> "040000"
