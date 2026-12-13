open Board_obj

let ( let* ) = Result.bind
let git dir args = Proc.run "git" ("-C" :: dir :: args)
let ok dir args = (git dir args).code = 0
let signal_remote = "refs/remotes/origin/p8-now"

let has sub text =
  let n = String.length sub in
  let rec go i = i + n <= String.length text && (String.sub text i n = sub || go (i + 1)) in
  go 0

let cut text sep =
  let n = String.length sep in
  let rec go i =
    if i + n > String.length text then None
    else if String.sub text i n = sep then Some (String.sub text 0 i, String.sub text (i + n) (String.length text - i - n))
    else go (i + 1)
  in
  go 0

let has_origin dir =
  (match Sys.getenv_opt "P8_OFFLINE" with Some s -> s = "" | None -> true) && ok dir [ "remote"; "get-url"; "origin" ]

(* "<project>/state.json" follows the board: the next Python event writes it again from the whole board. *)
let follows path = List.length (String.split_on_char '/' path) = 2 && Filename.basename path = "state.json"

(* One line of [git diff-tree -r]: ":<mode> <mode> <before> <after> <status>\t<path>". *)
let change line =
  match String.split_on_char '\t' line with
  | [ meta; path ] when not (follows path) -> (
      match String.split_on_char ' ' meta with _ :: _ :: before :: after :: _ -> Some (path, before, after) | _ -> None)
  | _ -> None

(* The files one event changes, or none when any of them is no longer on [onto] what the event started from. *)
let unmoved dir c onto =
  let changes = List.filter_map change (String.split_on_char '\n' (git dir [ "diff-tree"; "-r"; "--no-commit-id"; "--root"; c ]).out) in
  let still (path, before, _) = Option.value (blob_at dir (Some onto) path) ~default:zero = before in
  if List.for_all still changes then Some (List.map (fun (p, _, a) -> (p, a)) changes) else None

(* A commit object as Git stores it: its author line and its message, kept as they are. *)
let parts raw =
  let head, message = Option.value (cut raw "\n\n") ~default:(raw, "") in
  let author = List.find_map (fun l -> if String.length l > 7 && String.sub l 0 7 = "author " then Some (String.sub l 7 (String.length l - 7)) else None) (String.split_on_char '\n' head) in
  (Option.value author ~default:(ident "p8" 0.), message)

let replay_one dir (onto, dropped) c =
  let r = git dir [ "cat-file"; "commit"; c ] in
  let* raw = if r.code = 0 then Ok r.out else Error ("cannot read the board commit " ^ c) in
  let author, message = parts raw in
  match unmoved dir c onto with
  | None -> Ok (onto, List.hd (String.split_on_char '\n' message) :: dropped)
  | Some files ->
      let* next = commit dir ~parent:(Some onto) ~files ~ident:author message in
      Ok (next, dropped)

let replay dir ~mine ~theirs =
  let base = String.trim (git dir [ "merge-base"; mine; theirs ]).out in
  let range = if base = "" then mine else base ^ ".." ^ mine in
  let commits = String.split_on_char '\n' (String.trim (git dir [ "rev-list"; "--reverse"; range ]).out) in
  let commits = List.filter (( <> ) "") commits in
  let step (acc : (string * string list, string) result) c =
    let* at = acc in
    replay_one dir at c
  in
  let* last, dropped = List.fold_left step (Ok (theirs, [])) commits in
  Ok (last, List.rev dropped)

let ancestor dir a b = ok dir [ "merge-base"; "--is-ancestor"; a; b ]

(* Make the local board hold what origin has. False when the board moved meanwhile, so the caller starts again. *)
let take_in dir mine theirs =
  match mine with
  | None -> Ok (swap dir board theirs None, [])
  | Some m when ancestor dir m theirs -> Ok (swap dir board theirs mine, [])
  | Some m when ancestor dir theirs m -> Ok (true, [])
  | Some m ->
      let* next, dropped = replay dir ~mine:m ~theirs in
      Ok (swap dir board next mine, dropped)

type pushed = Pushed | Moved

let push dir mine =
  let r = git dir [ "push"; "-q"; "origin"; board ^ ":" ^ board ] in
  if r.code = 0 then (ignore (git dir [ "update-ref"; remote; mine ]); Ok Pushed)
  else if has "rejected" r.err || has "fetch first" r.err then Ok Moved
  else Error ("could not push the board: " ^ String.trim r.err)

let fetch dir =
  let r = git dir [ "fetch"; "-q"; "origin"; "+refs/heads/p8-board:" ^ remote ] in
  if r.code = 0 then Ok (tip dir remote)
  else if has "couldn't find remote ref" r.err then Ok None
  else Error ("could not reach origin: " ^ String.trim r.err)

(* One round: fetch, take in, push. None when origin or the board moved and the round must be run again. *)
let round dir =
  let* theirs = fetch dir in
  let mine = tip dir board in
  let* taken, dropped =
    match theirs with Some t when Some t <> mine -> take_in dir mine t | _ -> Ok (true, [])
  in
  let mine = tip dir board in
  if not taken then Ok (None, dropped)
  else if mine = None || mine = tip dir remote then Ok (Some (), dropped)
  else
    let* p = push dir (Option.get mine) in
    Ok ((if p = Pushed then Some () else None), dropped)

let sync dir =
  if not (has_origin dir) then Ok []
  else begin
    ignore (git dir [ "fetch"; "-q"; "origin"; "+refs/heads/p8-now:" ^ signal_remote ]);
    let rec go n dropped =
      if n = 0 then Error "the board on origin kept moving"
      else
        let* finished, more = round dir in
        if finished = None then go (n - 1) (dropped @ more) else Ok (dropped @ more)
    in
    go 5 []
  end
