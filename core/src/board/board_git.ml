let ( let* ) = Result.bind
let board = "refs/heads/p8-board"
let remote = "refs/remotes/origin/p8-board"
let signal = "refs/heads/p8-now"
let signal_remote = "refs/remotes/origin/p8-now"

(* How Git spells no object: the old value of a ref that must not exist yet, and a side of a diff that is absent. *)
let zero = String.make 40 '0'
let nothing (hash : string) : string option = if hash = zero then None else Some hash
let git (dir : string) (args : string list) : (Proc.output, Proc.failure) result = Proc.run "git" ("-C" :: dir :: args)

let failed (args : string list) (f : Proc.failure) : string =
  Printf.sprintf "git %s: %s: %s" (String.concat " " args) (Proc.ending_line f.ending) (String.trim f.printed.Proc.err)

let answer (dir : string) (args : string list) : (string, string) result =
  match git dir args with Ok printed -> Ok printed.Proc.out | Error f -> Error (failed args f)

let says (text : string) (sub : string) : bool =
  let n = String.length sub in
  let rec go i = i + n <= String.length text && (String.sub text i n = sub || go (i + 1)) in
  go 0

(* A question Git answers with exit 0 for yes and a silent exit 1 for no; anything else is a Git that failed. *)
let asked (dir : string) (args : string list) : (string option, string) result =
  match git dir args with
  | Ok printed -> Ok (Some (String.trim printed.Proc.out))
  | Error { Proc.ending = Proc.Exited 1; printed; _ } when String.trim printed.Proc.err = "" -> Ok None
  | Error f -> Error (failed args f)

(* An object of one kind, as the reader gives it; another kind, or none, is an error naming what was asked. *)
let of_kind (dir : string) (kind : Board_loose.kind) (name : string) : (Board_store.obj, string) result =
  let* found = Board_store.read dir name in
  match found with
  | Some o when o.kind = kind -> Ok o
  | Some o -> Error (Printf.sprintf "%s in %s is a %s, not a %s" name dir (Board_loose.kind_to_string o.kind) (Board_loose.kind_to_string kind))
  | None -> Error (Printf.sprintf "no object %s in %s" name dir)

(* A ref that exists but names a commit Git cannot read is an error, never no ref: the reader says only that nothing
   readable has the name, so Git is asked about the exact ref to tell the two apart. *)
let tip (dir : string) (ref : string) : (string option, string) result =
  let* found = Board_store.read dir ref in
  match found with
  | Some { kind = Board_loose.Commit; hash; _ } -> Ok (Some hash)
  | Some o -> Error (Printf.sprintf "%s in %s names %s, a %s and not a commit" ref dir o.hash (Board_loose.kind_to_string o.kind))
  | None ->
      let* named = Board_store.named_ref dir ref in
      if named then Error (Printf.sprintf "%s in %s names an object that is not a commit Git can read" ref dir)
      else Ok None

(* The header lines of a commit object, before the blank line. *)
let headers (data : string) : string list =
  let rec upto = function [] | "" :: _ -> [] | l :: rest -> l :: upto rest in
  upto (String.split_on_char '\n' data)

let header (word : string) (line : string) : string option =
  let n = String.length word + 1 in
  if String.length line > n && String.sub line 0 n = word ^ " " then Some (String.sub line n (String.length line - n)) else None

let tree_of (dir : string) (commit : string) : (string, string) result =
  let* c = of_kind dir Board_loose.Commit commit in
  Option.to_result ~none:("the commit " ^ commit ^ " names no tree") (List.find_map (header "tree") (headers c.data))

let blob_at (dir : string) (commit : string option) (path : string) : (string option, string) result =
  match commit with
  | None -> Ok None
  | Some c -> Result.map (Option.map (fun (o : Board_store.obj) -> o.hash)) (Board_store.read dir (c ^ ":" ^ path))

let cat (dir : string) (hash : string) : (string, string) result =
  let* found = Board_store.read dir hash in
  Option.to_result ~none:(Printf.sprintf "no object %s in %s" hash dir) (Option.map (fun (o : Board_store.obj) -> o.data) found)

let write_blob (dir : string) (contents : string) : (string, string) result = Board_store.write dir Board_loose.Blob contents

(* ls-tree -z is Git's machine-readable interface: the first tab ends metadata, NUL ends each name. *)
let tree_entry (row : string) : (Board_tree.entry, string) result =
  match String.index_opt row '\t' with
  | Some at -> (
      match String.split_on_char ' ' (String.sub row 0 at) with
      | [ mode; word; hash ] ->
          let* kind = Board_tree.mode_of mode in
          let expected = match kind with Board_tree.Tree -> "tree" | Board_tree.Blob _ -> "blob" in
          if word <> expected then Error ("git ls-tree gave an unexpected kind: " ^ row)
          else Ok { Board_tree.name = String.sub row (at + 1) (String.length row - at - 1); kind; hash }
      | _ -> Error ("git ls-tree gave an invalid entry: " ^ row))
  | None -> Error ("git ls-tree gave an entry without a name: " ^ row)

let read_tree (dir : string) (tree : string option) : (Board_tree.entry list, string) result =
  match tree with
  | None -> Ok []
  | Some t ->
      let* _ = of_kind dir Board_loose.Tree t in
      let* out = answer dir [ "ls-tree"; "--full-tree"; "-z"; t ] in
      let rows = List.filter (( <> ) "") (String.split_on_char '\000' out) in
      List.fold_left (fun acc row -> let* held = acc in let* entry = tree_entry row in Ok (entry :: held)) (Ok []) rows
      |> Result.map List.rev

let folder_at (dir : string) (commit : string) (folder : string) : (Board_tree.entry list, string) result =
  let* found = Board_store.read dir (commit ^ ":" ^ folder) in
  match found with
  | Some { kind = Board_loose.Tree; hash; _ } -> read_tree dir (Some hash)
  | Some _ | None -> Ok []

let write_tree (dir : string) (held : Board_tree.entry list) : (string, string) result =
  let row (e : Board_tree.entry) =
    let word = match e.kind with Board_tree.Tree -> "tree" | Board_tree.Blob _ -> "blob" in
    Printf.sprintf "%s %s %s\t%s\000" (Board_tree.mode_to e.kind) word e.hash e.name in
  Proc.run "git" [ "-C"; dir; "mktree"; "-z" ] ~stdin:(String.concat "" (List.map row held))
  |> Result.map (fun (out : Proc.output) -> String.trim out.out)
  |> Result.map_error Proc.failure_line

type commit = { tree : string; parent : string option; ident : string; message : string }

let write_commit (dir : string) (c : commit) : (string, string) result =
  let parents = Option.fold c.parent ~none:"" ~some:(fun p -> "parent " ^ p ^ "\n") in
  let text = Printf.sprintf "tree %s\n%sauthor %s\ncommitter %s\n\n%s" c.tree parents c.ident c.ident c.message in
  Board_store.write dir Board_loose.Commit text

type swap = Swapped | Lost

(* update-ref refuses a ref that is no longer [was], or one another writer holds locked this instant: both are a race
   lost. Any other refusal is a Git that failed. *)
let swap (dir : string) (ref : string) ~(next : string) ~(was : string option) : (swap, string) result =
  let args = [ "update-ref"; ref; next; Option.value was ~default:zero ] in
  match git dir args with
  | Ok _ -> Ok Swapped
  | Error (f : Proc.failure) when List.exists (says f.printed.Proc.err) [ "but expected"; "already exists"; ".lock': File exists"; "cannot lock ref" ] -> Ok Lost
  | Error f -> Error (failed args f)

type stored = { author : string; message : string }

(* A commit object: header lines, a blank line, then the message as it was written. *)
let stored (raw : string) : (stored, string) result =
  let n = String.length raw in
  let rec blank i = if i + 1 >= n then n else if raw.[i] = '\n' && raw.[i + 1] = '\n' then i else blank (i + 1) in
  let at = blank 0 in
  let message = if at >= n then "" else String.sub raw (at + 2) (n - at - 2) in
  match List.find_map (header "author") (headers raw) with
  | Some author -> Ok { author; message }
  | None -> Error "a board commit with no author line"

let read_commit (dir : string) (hash : string) : (stored, string) result =
  Result.bind (of_kind dir Board_loose.Commit hash) (fun o -> stored o.data)

(* At most this many commits are followed one by one before Git is asked about the whole history. *)
let short = 20

let reaches (dir : string) ~(from : string) ~(back_to : string) : (bool, string) result =
  let rec walk at n =
    if at = back_to then Ok true
    else if n = 0 then Ok false
    else
      let* c = of_kind dir Board_loose.Commit at in
      match List.filter_map (header "parent") (headers c.data) with [ p ] -> walk p (n - 1) | [] | _ :: _ -> Ok false
  in
  walk from short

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
