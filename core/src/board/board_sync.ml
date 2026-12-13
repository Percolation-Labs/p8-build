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
      let* behind = Board_git.is_ancestor dir m theirs in
      if behind then moved theirs ~was:mine []
      else
        let* ahead = Board_git.is_ancestor dir theirs m in
        if ahead then Ok (Taken [])
        else
          let* next, dropped = replay dir ~mine:m ~theirs in
          moved next ~was:mine dropped

(* One round of fetch, take in, push. [Again] when origin or the board moved and the round must be run again. *)
type round = Finished of string list | Again of string list

let push_mine (dir : string) (dropped : string list) : (round, string) result =
  let* mine = Board_git.tip dir Board_git.board in
  let* pushed_last = Board_git.tip dir Board_git.remote in
  match mine with
  | None -> Ok (Finished dropped)
  | Some m when Some m = pushed_last -> Ok (Finished dropped)
  | Some mine -> (
      let* pushed = Board_git.push_board dir mine in
      match pushed with Board_git.Pushed -> Ok (Finished dropped) | Board_git.Moved -> Ok (Again dropped))

let round (dir : string) : (round, string) result =
  let* theirs = Board_git.fetch_board dir in
  let* mine = Board_git.tip dir Board_git.board in
  let* taken = match theirs with Some t when Some t <> mine -> take_in dir mine t | _ -> Ok (Taken []) in
  match taken with Board_moved -> Ok (Again []) | Taken dropped -> push_mine dir dropped

let sync (dir : string) : (string list, string) result =
  if not (Board_git.has_origin dir) then Ok []
  else begin
    let* () = Board_git.fetch_signal dir in
    let rec go n dropped =
      if n = 0 then Error "the board on origin kept moving: five rounds of fetch and push each found it moved"
      else
        let* r = round dir in
        match r with Finished more -> Ok (dropped @ more) | Again more -> go (n - 1) (dropped @ more)
    in
    go 5 []
  end
