let ( let* ) = Result.bind

(* "<project>/state.json" follows the board: the next event writes it again from the whole board. *)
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
type round = Finished of string list | Pushed_now of string list | Refused of string list | Moved_here

(* A board whose every object can be read, walked only where origin's board does not reach: a bad tree never leaves. *)
let whole (dir : string) (mine : string) (theirs : string option) : (unit, string) result =
  let not_theirs = match theirs with Some t -> [ "--not"; t ] | None -> [] in
  match Board_git.git dir ([ "rev-list"; "--objects"; "--missing=error"; mine ] @ not_theirs) with
  | Ok _ -> Ok ()
  | Error (f : Proc.failure) ->
      let said = List.rev (List.filter (( <> ) "") (String.split_on_char '\n' f.printed.Proc.err)) in
      Error ("the board this clone built is not whole, so nothing was pushed: " ^ match said with l :: _ -> l | [] -> "git gave no reason")

let push_mine ?(tool : string option) (dir : string) (dropped : string list) : (round, string) result =
  let* mine = Board_git.tip dir Board_git.board in
  let* pushed_last = Board_git.tip dir Board_git.remote in
  match mine with
  | None -> Ok (Finished dropped)
  | Some m when Some m = pushed_last -> Ok (Finished dropped)
  | Some mine -> (
      let* () = whole dir mine pushed_last in
      let* pushed = Board_reach.push_board ?tool dir mine in
      match pushed with Board_reach.Pushed -> Ok (Pushed_now dropped) | Board_reach.Moved -> Ok (Refused dropped))

let round ?(tool : string option) (dir : string) (how : Board_reach.freshness) : (round, string) result =
  match Board_reach.fetch dir how with
  | Board_reach.Unreached e -> Error ("could not reach origin: " ^ e)
  | Board_reach.Locked_out e -> Error e
  | Board_reach.Fetched -> (
      let* theirs = Board_git.tip dir Board_git.remote in
      let* mine = Board_git.tip dir Board_git.board in
      let* taken = match theirs with Some t when Some t <> mine -> take_in dir mine t | Some _ | None -> Ok (Taken []) in
      match taken with Board_moved -> Ok Moved_here | Taken dropped -> push_mine ?tool dir dropped)

(* How many rounds of fetch and push one write of the board took, one line each in the clone's Git folder, so a run of
   many agents can say how much they fought over the board. *)
let tally (dir : string) (rounds : int) : unit =
  match Board_store.where dir with
  | Ok w -> (
      let folder = Filename.concat w.common "p8" in
      try
        if not (Sys.file_exists folder) then Sys.mkdir folder 0o755;
        Out_channel.with_open_gen [ Open_append; Open_creat ] 0o644 (Filename.concat folder "board-rounds") (fun oc ->
            output_string oc (string_of_int rounds ^ "\n"))
      with Sys_error _ -> ())
  | Error _ -> ()

let patience = 30.  (* seconds a write may keep finding origin's board moved before it gives up *)

let sync ?(tool : string option) (dir : string) : (string list, string) result =
  if not (Board_reach.has_origin dir) then Ok []
  else
    let until = Unix.gettimeofday () +. patience in
    (* Origin moved first: wait a time that grows at random, so agents that collided spread out. *)
    let rec go n how dropped =
      if n > 1 && Unix.gettimeofday () >= until then
        Error (Printf.sprintf "the board on origin kept moving through %d rounds of fetch and push in %.0f seconds" (n - 1) patience)
      else
        let* r = round ?tool dir how in
        match r with
        | Finished more -> Ok (dropped @ more)
        | Pushed_now more -> tally dir n; Ok (dropped @ more)
        | Refused more -> Unix.sleepf (Random.float (0.05 *. float_of_int (min n 10))); go (n + 1) Board_reach.Again (dropped @ more)
        | Moved_here -> go (n + 1) Board_reach.Once dropped
    in
    Random.self_init ();
    go 1 Board_reach.Once []
