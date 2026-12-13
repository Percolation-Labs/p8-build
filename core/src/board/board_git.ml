let ( let* ) = Result.bind
let board = "refs/heads/p8-board"
let remote = "refs/remotes/origin/p8-board"
let signal = "refs/heads/p8-now"
let signal_remote = "refs/remotes/origin/p8-now"

(* How Git spells no object: the old value of a ref that must not exist yet, and a side of a diff that is absent. *)
let zero = String.make 40 '0'
let nothing (hash : string) : string option = if hash = zero then None else Some hash
let git (dir : string) ?(stdin : string option) (args : string list) : Proc.result = Proc.run ?stdin "git" ("-C" :: dir :: args)

let failed (args : string list) (r : Proc.result) : string =
  Printf.sprintf "git %s: exit %d: %s" (String.concat " " args) r.code (String.trim r.err)

let answer (dir : string) ?(stdin : string option) (args : string list) : (string, string) result =
  let r = git dir ?stdin args in
  if r.code = 0 then Ok r.out else Error (failed args r)

let trimmed (dir : string) ?(stdin : string option) (args : string list) : (string, string) result =
  Result.map String.trim (answer dir ?stdin args)

let says (text : string) (sub : string) : bool =
  let n = String.length sub in
  let rec go i = i + n <= String.length text && (String.sub text i n = sub || go (i + 1)) in
  go 0

(* A question Git answers with exit 0 for yes and a silent exit 1 for no; anything else is a Git that failed. *)
let asked (dir : string) (args : string list) : (string option, string) result =
  let r = git dir args in
  if r.code = 0 then Ok (Some (String.trim r.out))
  else if r.code = 1 && String.trim r.err = "" then Ok None
  else Error (failed args r)

(* A ref that exists but names a commit Git cannot read is an error, never no ref: [rev-parse --verify] of the ref alone
   reads only its name, so a quiet no on the commit after a yes on the name is a history that is not there. *)
let tip (dir : string) (ref : string) : (string option, string) result =
  match asked dir [ "rev-parse"; "-q"; "--verify"; ref ^ "^{commit}" ] with
  | Ok None -> (
      match asked dir [ "rev-parse"; "-q"; "--verify"; ref ] with
      | Ok (Some named) -> Error (Printf.sprintf "%s in %s names %s, which is not a commit Git can read" ref dir named)
      | other -> other)
  | found -> found
let tree_of (dir : string) (commit : string) : (string, string) result = trimmed dir [ "rev-parse"; commit ^ "^{tree}" ]

let blob_at (dir : string) (commit : string option) (path : string) : (string option, string) result =
  match commit with None -> Ok None | Some c -> asked dir [ "rev-parse"; "-q"; "--verify"; c ^ ":" ^ path ]

let cat (dir : string) (hash : string) : (string, string) result = answer dir [ "cat-file"; "-p"; hash ]
let write_blob (dir : string) (contents : string) : (string, string) result = trimmed dir ~stdin:contents [ "hash-object"; "-w"; "--stdin" ]

(* One record of [ls-tree -z]: "<mode> <type> <hash>\t<name>". The type is the mode's, so only the mode is read. *)
let entry (record : string) : (Board_tree.entry, string) result =
  match String.index_opt record '\t' with
  | None -> Error ("ls-tree gave a line with no name: " ^ record)
  | Some at -> (
      let name = String.sub record (at + 1) (String.length record - at - 1) in
      match String.split_on_char ' ' (String.sub record 0 at) with
      | [ mode; _; hash ] ->
          let* kind = Board_tree.mode_of mode in
          Ok { Board_tree.name; kind; hash }
      | _ -> Error ("ls-tree gave a line that is not <mode> <type> <hash>: " ^ record))

let entries (out : string) : (Board_tree.entry list, string) result =
  let add acc record =
    let* got = acc in
    if record = "" then Ok got else Result.map (fun e -> e :: got) (entry record)
  in
  Result.map List.rev (List.fold_left add (Ok []) (String.split_on_char '\000' out))

let read_tree (dir : string) (tree : string option) : (Board_tree.entry list, string) result =
  match tree with None -> Ok [] | Some t -> Result.bind (answer dir [ "ls-tree"; "--full-tree"; "-z"; t ]) entries

let files_at (dir : string) (commit : string) : (Board_tree.entry list, string) result =
  Result.bind (answer dir [ "ls-tree"; "-r"; "--full-tree"; "-z"; commit ]) entries

let write_tree (dir : string) (held : Board_tree.entry list) : (string, string) result =
  let line (e : Board_tree.entry) =
    let word = match e.kind with Board_tree.Tree -> "tree" | Board_tree.Blob _ -> "blob" in
    Printf.sprintf "%s %s %s\t%s\000" (Board_tree.mode_to e.kind) word e.hash e.name
  in
  trimmed dir ~stdin:(String.concat "" (List.map line held)) [ "mktree"; "-z" ]

type commit = { tree : string; parent : string option; ident : string; message : string }

let write_commit (dir : string) (c : commit) : (string, string) result =
  let parents = Option.fold c.parent ~none:"" ~some:(fun p -> "parent " ^ p ^ "\n") in
  let text = Printf.sprintf "tree %s\n%sauthor %s\ncommitter %s\n\n%s" c.tree parents c.ident c.ident c.message in
  trimmed dir ~stdin:text [ "hash-object"; "-t"; "commit"; "-w"; "--stdin" ]

type swap = Swapped | Lost

(* update-ref refuses a ref that is no longer [was], or one another writer holds locked this instant: both are a race
   lost. Any other refusal is a Git that failed. *)
let swap (dir : string) (ref : string) ~(next : string) ~(was : string option) : (swap, string) result =
  let args = [ "update-ref"; ref; next; Option.value was ~default:zero ] in
  let r = git dir args in
  if r.code = 0 then Ok Swapped
  else if List.exists (says r.err) [ "but expected"; "already exists"; ".lock': File exists" ] then Ok Lost
  else Error (failed args r)

type stored = { author : string; message : string }

(* A commit object: header lines, a blank line, then the message as it was written. *)
let stored (raw : string) : (stored, string) result =
  let n = String.length raw in
  let rec blank i = if i + 1 >= n then n else if raw.[i] = '\n' && raw.[i + 1] = '\n' then i else blank (i + 1) in
  let at = blank 0 in
  let message = if at >= n then "" else String.sub raw (at + 2) (n - at - 2) in
  let author l = if String.length l > 7 && String.sub l 0 7 = "author " then Some (String.sub l 7 (String.length l - 7)) else None in
  match List.find_map author (String.split_on_char '\n' (String.sub raw 0 at)) with
  | Some author -> Ok { author; message }
  | None -> Error "a board commit with no author line"

let read_commit (dir : string) (hash : string) : (stored, string) result =
  Result.bind (answer dir [ "cat-file"; "commit"; hash ]) stored

type diff = { path : string; before : string option; after : Board_tree.change }

(* [diff-tree -z] gives ":<mode> <mode> <before> <after> <status>" and then the path, each ended by a NUL. *)
let rec diffs (fields : string list) : (diff list, string) result =
  match fields with
  | [] | [ "" ] -> Ok []
  | meta :: path :: rest -> (
      match String.split_on_char ' ' meta with
      | [ _; _; before; after; _ ] ->
          let after = match nothing after with None -> Board_tree.Remove | Some b -> Board_tree.Put b in
          Result.map (fun more -> { path; before = nothing before; after } :: more) (diffs rest)
      | _ -> Error ("diff-tree gave a line that is not a change: " ^ meta))
  | [ meta ] -> Error ("diff-tree gave a change with no path: " ^ meta)

let diff (dir : string) (commit : string) : (diff list, string) result =
  Result.bind (answer dir [ "diff-tree"; "-r"; "-z"; "--no-commit-id"; "--root"; commit ]) (fun out -> diffs (String.split_on_char '\000' out))

let merge_base (dir : string) (a : string) (b : string) : (string option, string) result = asked dir [ "merge-base"; a; b ]

let is_ancestor (dir : string) (a : string) (b : string) : (bool, string) result =
  Result.map Option.is_some (asked dir [ "merge-base"; "--is-ancestor"; a; b ])

let commits_since (dir : string) ~(base : string option) (tip : string) : (string list, string) result =
  let range = Option.fold base ~none:tip ~some:(fun b -> b ^ ".." ^ tip) in
  Result.map (fun out -> List.filter (( <> ) "") (String.split_on_char '\n' out)) (answer dir [ "rev-list"; "--reverse"; range ])

let has_origin (dir : string) : bool =
  let offline = match Sys.getenv_opt "P8_OFFLINE" with Some s -> s <> "" | None -> false in
  (not offline) && (git dir [ "remote"; "get-url"; "origin" ]).code = 0

let fetch_board (dir : string) : (string option, string) result =
  let r = git dir [ "fetch"; "-q"; "origin"; "+refs/heads/p8-board:" ^ remote ] in
  if r.code = 0 then tip dir remote
  else if says r.err "couldn't find remote ref" then Ok None
  else Error ("could not reach origin: " ^ String.trim r.err)

let fetch_signal (dir : string) : (unit, string) result =
  let r = git dir [ "fetch"; "-q"; "origin"; "+refs/heads/p8-now:" ^ signal_remote ] in
  if r.code = 0 || says r.err "couldn't find remote ref" then Ok () else Error ("could not reach origin: " ^ String.trim r.err)

type pushed = Pushed | Moved

let push_board (dir : string) (mine : string) : (pushed, string) result =
  let r = git dir [ "push"; "-q"; "origin"; board ^ ":" ^ board ] in
  if r.code = 0 then Result.map (fun _ -> Pushed) (answer dir [ "update-ref"; remote; mine ])
  else if says r.err "rejected" || says r.err "fetch first" then Ok Moved
  else Error ("could not push the board: " ^ String.trim r.err)
