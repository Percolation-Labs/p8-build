let ( let* ) = Result.bind

(* "<project>/state.json" follows the board: the next Python event writes it again from the whole board. *)
let follows (path : string) : bool = List.length (String.split_on_char '/' path) = 2 && Filename.basename path = "state.json"

(* An event goes on [onto] only while every file it changes is still there what it started from. *)
type carried = Carried of Board_tree.edit list | Moved_under

let carried (dir : string) (commit : string) ~(onto : string) : (carried, string) result =
  let* all = Board_git.diff dir commit in
  let changes = List.filter (fun (d : Board_git.diff) -> not (follows d.path)) all in
  let still acc (d : Board_git.diff) =
    let* all_still = acc in
    Result.map (fun now -> all_still && now = d.before) (Board_git.blob_at dir (Some onto) d.path)
  in
  let* unmoved = List.fold_left still (Ok true) changes in
  if unmoved then Ok (Carried (List.map (fun (d : Board_git.diff) -> { Board_tree.path = d.path; change = d.after }) changes))
  else Ok Moved_under

(* The first line of a commit message. *)
let subject (message : string) : string = match String.split_on_char '\n' message with first :: _ -> first | [] -> message

type replayed = { last : string; dropped : string list  (** subjects, newest first *) }

let replay_one (dir : string) (r : replayed) (commit : string) : (replayed, string) result =
  let* stored = Board_git.read_commit dir commit in
  let* event = carried dir commit ~onto:r.last in
  match event with
  | Moved_under -> Ok { r with dropped = subject stored.message :: r.dropped }
  | Carried edits ->
      let* last = Board_obj.commit dir ~parent:(Some r.last) ~edits ~ident:stored.author stored.message in
      Ok { r with last }

let replay (dir : string) ~(mine : string) ~(theirs : string) : (string * string list, string) result =
  let* base = Board_git.merge_base dir mine theirs in
  let* commits = Board_git.commits_since dir ~base mine in
  let step acc c = Result.bind acc (fun r -> replay_one dir r c) in
  let* r = List.fold_left step (Ok { last = theirs; dropped = [] }) commits in
  Ok (r.last, List.rev r.dropped)

(* Whether [a] is [b] or before it: read through the reader where it is near, as it is after an event of either side,
   and asked of Git for the whole history only otherwise. *)
let before (dir : string) (a : string) (b : string) : (bool, string) result =
  let* near = Board_git.reaches dir ~from:b ~back_to:a in
  if near then Ok true else Board_git.is_ancestor dir a b

(* Make the local board hold what origin has, with the subjects of the events dropped on the way. *)
type taken = Taken of string list | Board_moved

let take_in (dir : string) (mine : string option) (theirs : string) : (taken, string) result =
  let moved next ~was dropped =
    let* swapped = Board_git.swap dir Board_git.board ~next ~was in
    match swapped with Board_git.Swapped -> Ok (Taken dropped) | Board_git.Lost -> Ok Board_moved
  in
  match mine with
  | None -> moved theirs ~was:None []
  | Some m ->
      let* ahead = before dir theirs m in
      if ahead then Ok (Taken [])
      else
        let* behind = before dir m theirs in
        if behind then moved theirs ~was:mine []
        else
          let* next, dropped = replay dir ~mine:m ~theirs in
          moved next ~was:mine dropped

(* One round of fetch, take in, push: done, refused by origin (so origin is fetched again), or beaten here by another
   writer of this clone's board (so the round is run again on what origin was already seen to hold). *)
type round = Finished of string list | Refused of string list | Moved_here

let push_mine ?(tool : string option) (dir : string) (dropped : string list) : (round, string) result =
  let* mine = Board_git.tip dir Board_git.board in
  let* pushed_last = Board_git.tip dir Board_git.remote in
  match mine with
  | None -> Ok (Finished dropped)
  | Some m when Some m = pushed_last -> Ok (Finished dropped)
  | Some mine -> (
      let* pushed = Board_reach.push_board ?tool dir mine in
      match pushed with Board_reach.Pushed -> Ok (Finished dropped) | Board_reach.Moved -> Ok (Refused dropped))

let round ?(tool : string option) (dir : string) (how : Board_reach.freshness) : (round, string) result =
  match Board_reach.fetch dir how with
  | Board_reach.Unreached e -> Error ("could not reach origin: " ^ e)
  | Board_reach.Locked_out e -> Error e
  | Board_reach.Fetched -> (
      let* theirs = Board_git.tip dir Board_git.remote in
      let* mine = Board_git.tip dir Board_git.board in
      let* taken = match theirs with Some t when Some t <> mine -> take_in dir mine t | Some _ | None -> Ok (Taken []) in
      match taken with Board_moved -> Ok Moved_here | Taken dropped -> push_mine ?tool dir dropped)

let sync ?(tool : string option) (dir : string) : (string list, string) result =
  if not (Board_reach.has_origin dir) then Ok []
  else
    let rec go n how dropped =
      if n = 0 then Error "the board on origin kept moving: five rounds of fetch and push each found it moved"
      else
        let* r = round ?tool dir how in
        match r with
        | Finished more -> Ok (dropped @ more)
        | Refused more -> go (n - 1) Board_reach.Again (dropped @ more)
        | Moved_here -> go (n - 1) Board_reach.Once dropped
    in
    go 5 Board_reach.Once []
