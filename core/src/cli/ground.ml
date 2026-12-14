let ( let* ) = Result.bind
let sprintf = Printf.sprintf

(* The board as one ask sees it. The trunk's Card lines are read under the project's own folder, as p8 done reads them. *)
let carried (p : Project.t) =
  let args = [ "log"; "--format=%(trailers:key=Card,valueonly)"; "--"; "." ] in
  match Git.git p.root args with
  | Error (f : Proc.failure) -> Error (sprintf "git %s in %s failed: %s" (String.concat " " args) p.root (String.trim f.printed.Proc.err))
  | Ok printed -> Ok (List.sort_uniq compare (List.filter (( <> ) "") (List.map String.trim (String.split_on_char '\n' printed.Proc.out))))

(* The board's events from its tip as the reader sees it: this clone's board, else origin's as last fetched. *)
let board_events (p : Project.t) =
  let* mine = Board_git.tip p.repo Board_git.board in
  let* tip = match mine with Some _ -> Ok mine | None -> Board_git.tip p.repo Board_git.remote in
  match tip with None -> Ok [] | Some t -> Git.events_at p.repo ~project:p.schematic.name t

(* Board and Git are given the top of the repository, because the board is one branch of the whole repository. A board,
   a signal branch or a trunk Git cannot read is an error, so it is never taken for one on which nobody holds anything
   or every holder is silent. *)
let read_board (p : Project.t) worked =
  let project = p.schematic.name in
  let* events = board_events p in
  let* cards = Board.cards p.repo ~project in
  let* flashes = Board.latest_flashes p.repo ~project in
  let* carried = carried p in
  Ok ({ Lease.events; flashes; worked; carried }, Lease.holds cards)

(* The p8.py of the tool that asked, named as the second word of its state writer: its guard is the push hook a push
   of the board may leave out. *)
let tool_of (state_by : string list) = match state_by with [ _; entry ] when Filename.basename entry = "p8.py" -> Some entry | _ -> None

(* Where an ask stands: on origin's board as this sync left it, or on this clone's alone, with what origin said. *)
type ground = On_origin | Local_only of string

let sync (p : Project.t) ~state_by =
  match Board.sync ?tool:(tool_of state_by) p.repo with
  | Ok dropped -> List.iter (fun s -> print_endline ("dropped on sync, origin had changed what it wrote first: " ^ s)) dropped; On_origin
  | Error e -> Local_only e

(* Said with the verdict, never instead of it: a lease decided without origin's board may grant what another holds there. *)
let decided_on = function
  | On_origin -> ()
  | Local_only e ->
      print_endline ("this was decided on this clone's board alone, not on origin's, so a holder this clone has not seen may hold the same module: " ^ e)

let written_on = function
  | On_origin -> ()
  | Local_only e -> print_endline ("this is written on this clone's board and not yet on origin's; the next sync sends it: " ^ e)
