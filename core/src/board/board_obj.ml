let zero = String.make 40 '0'
let board = "refs/heads/p8-board"
let remote = "refs/remotes/origin/p8-board"
let ( let* ) = Result.bind

let answer dir ?stdin args =
  let r = Proc.run ?stdin "git" ("-C" :: dir :: args) in
  if r.code = 0 then Ok (String.trim r.out) else Error (Printf.sprintf "git %s: %s" (String.concat " " args) (String.trim r.err))

let tip dir ref = Result.to_option (answer dir [ "rev-parse"; "-q"; "--verify"; ref ^ "^{commit}" ])

let blob_at dir commit path =
  Option.bind commit (fun c -> Result.to_option (answer dir [ "rev-parse"; "-q"; "--verify"; c ^ ":" ^ path ]))

let cat dir sha =
  let r = Proc.run "git" [ "-C"; dir; "cat-file"; "-p"; sha ] in
  if r.code = 0 then Some r.out else None

let write_blob dir contents = answer dir ~stdin:contents [ "hash-object"; "-w"; "--stdin" ]

(* One entry of [git ls-tree -z]: "<mode> <type> <hash>\t<name>". *)
let entry line =
  match String.index_opt line '\t' with
  | None -> None
  | Some at -> (
      let name = String.sub line (at + 1) (String.length line - at - 1) in
      match String.split_on_char ' ' (String.sub line 0 at) with
      | [ mode; kind; sha ] -> Some (name, (mode, kind, sha))
      | _ -> None)

let entries dir tree =
  match tree with
  | None -> Ok []
  | Some t ->
      let* out = answer dir [ "ls-tree"; "--full-tree"; "-z"; t ] in
      Ok (List.filter_map entry (String.split_on_char '\000' out))

let split path =
  match String.index_opt path '/' with
  | None -> (path, None)
  | Some at -> (String.sub path 0 at, Some (String.sub path (at + 1) (String.length path - at - 1)))

(* The files grouped by the first part of their path: a file of this folder, or the files of one folder in it. *)
let groups files =
  let heads = List.sort_uniq compare (List.map (fun (p, _) -> fst (split p)) files) in
  let under h =
    List.filter_map (fun (p, sha) -> match split p with h', Some rest when h' = h -> Some (rest, sha) | _ -> None) files
  in
  let here h = List.find_map (fun (p, sha) -> if p = h then Some sha else None) files in
  List.map (fun h -> (h, here h, under h)) heads

let subtree held name =
  match List.assoc_opt name held with Some (_, "tree", sha) -> Some sha | _ -> None

let mktree dir held =
  let line (name, (mode, kind, sha)) = Printf.sprintf "%s %s %s\t%s\000" mode kind sha name in
  answer dir ~stdin:(String.concat "" (List.map line held)) [ "mktree"; "-z" ]

(* The tree [base] with these files changed: every folder on a changed path is written again, nothing else is. *)
let rec changed dir base files =
  let* held = entries dir base in
  let step acc (name, blob, inner) =
    let* kept = acc in
    let rest = List.remove_assoc name kept in
    match blob with
    | Some sha when sha = zero -> Ok rest
    | Some sha -> Ok ((name, ("100644", "blob", sha)) :: rest)
    | None ->
        let* t = changed dir (subtree held name) inner in
        Ok ((name, ("040000", "tree", t)) :: rest)
  in
  let* now = List.fold_left step (Ok held) (groups files) in
  mktree dir now

let ident who now = Printf.sprintf "%s <%s@p8.local> %d +0000" who who (int_of_float now)

let commit dir ~parent ~files ~ident message =
  let* base = match parent with None -> Ok None | Some p -> Result.map Option.some (answer dir [ "rev-parse"; p ^ "^{tree}" ]) in
  let* tree = changed dir base files in
  let parents = match parent with None -> "" | Some p -> "parent " ^ p ^ "\n" in
  let text = Printf.sprintf "tree %s\n%sauthor %s\ncommitter %s\n\n%s" tree parents ident ident message in
  answer dir ~stdin:text [ "hash-object"; "-t"; "commit"; "-w"; "--stdin" ]

let swap dir ref next old =
  (Proc.run "git" [ "-C"; dir; "update-ref"; ref; next; Option.value old ~default:zero ]).code = 0
