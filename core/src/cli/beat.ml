type who = { agent : string; card : string }

let every_secs = 45.

let who ~agent ~card =
  match (agent, card) with
  | Some agent, Some card -> Ok (Some { agent; card })
  | None, None -> Ok None
  | Some _, None -> Error "a beat needs the card too: --agent A --card C"
  | None, Some _ -> Error "a beat needs the agent too: --agent A --card C"

let progress_args w (flashes : Flash_types.flash list) ~doing =
  let mine = List.find_opt (fun (f : Flash_types.flash) -> f.agent = w.agent && f.card = w.card) flashes in
  let step, of_ = match mine with Some f -> (f.step, f.of_) | None -> (1, 1) in
  [ "progress"; w.card; "--agent"; w.agent; "--step"; string_of_int step; "--of"; string_of_int of_; "--doing"; doing ]

let flash (p : Project.t) w ~doing =
  let flashes = Result.value (Board.latest_flashes p.repo ~project:p.schematic.name) ~default:[] in
  (* A beat is a sign and nothing else: a flash that could not be given changes nothing the caller can do about it. *)
  match Proc.run (Filename.concat p.repo "p8") (progress_args w flashes ~doing) with Ok _ | Error _ -> ()

let rec beat p w ~doing ~parent =
  Unix.sleepf every_secs;
  if Unix.getppid () = parent then (
    flash p w ~doing;
    beat p w ~doing ~parent)

let start p w ~doing =
  flush_all ();
  let parent = Unix.getpid () in
  match Unix.fork () with
  | 0 ->
      (* the beat prints nothing, and a caller that reads what the command printed does not wait for it *)
      let null = Unix.openfile "/dev/null" [ Unix.O_RDWR ] 0 in
      Unix.dup2 null Unix.stdout; Unix.dup2 null Unix.stderr;
      beat p w ~doing ~parent; Unix._exit 0
  | _child -> Ok ()
  | exception Unix.Unix_error (e, _, _) -> Error ("could not start the beat of " ^ w.agent ^ " on " ^ w.card ^ ": " ^ Unix.error_message e)
