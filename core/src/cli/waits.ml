let ( let* ) = Result.bind

let usage = ("waits", "waits [--at COMMIT] [--changed PATH=BLOB]... [--event] [--undelivered] [--needs] [--agents] [--worked CARD=SECONDS,...] [--faults]: what waits on somebody at a board commit, one line of JSON")

type ask = { dir : string; at : string option; changed : (string * string) list; event : bool; undelivered : bool; needs : bool; agents : bool; worked : (string * float) list; faults : bool }

(* The options that stand alone. *)
let switch a = function
  | "--event" -> Some { a with event = true }
  | "--undelivered" -> Some { a with undelivered = true }
  | "--needs" -> Some { a with needs = true }
  | "--agents" -> Some { a with agents = true }
  | "--faults" -> Some { a with faults = true }
  | _ -> None

let rec parse a = function
  | [] -> Ok a
  | "--project" :: dir :: rest -> parse { a with dir } rest
  | "--at" :: at :: rest -> parse { a with at = Some at } rest
  | "--worked" :: said :: rest -> let* worked = Asking.worked said in parse { a with worked } rest
  | "--changed" :: pair :: rest when String.contains pair '=' ->
      let cut = String.rindex pair '=' in
      parse { a with changed = (String.sub pair 0 cut, String.sub pair (cut + 1) (String.length pair - cut - 1)) :: a.changed } rest
  | word :: rest -> ( match switch a word with Some a -> parse a rest | None -> Error ("unknown or incomplete option " ^ word))

(* The shared folder is read again for a command, and for an event that may have moved it. *)
let faults (m : Moment.t) ~event needs =
  let newest = if event then List.nth_opt (List.rev m.events) 0 else None in
  Result.map (fun folder -> Faults.lines m folder needs) (Folder.read m.project ~fresh:(Faults.fresh newest))

let answer (p : Project.t) a =
  let event = if a.event then Some (In_channel.input_all stdin) else None in
  let* m = Moment.read p ~at:a.at ~changed:a.changed ~event ~worked:a.worked in
  let* found = if a.needs || a.agents || a.faults then Needs.read m else Ok [] in
  let needs = if a.needs then [ ("needs", `List (List.map Needs.to_json found)) ] else [] in
  let* lines = if a.faults then faults m ~event:a.event found else Ok [] in
  let agents = if a.agents then Roster.to_json m (Roster.read m found) else [] in
  let limit = Standing.limit m and now = m.now in
  let drawn = List.map (fun c -> Jx.str c "id") (Jx.list p.schematic.raw "cards") in
  let late = if a.undelivered then Watch_undelivered.(faults p ~now ~limit (waiting m.events m.cards)) else [] in
  let strings l = `List (List.map (fun s -> `String s) l) in
  Ok (`Assoc ([ ("idle", strings Watch_idle.(overdue ~now ~limit (free ~drawn m.events m.cards))); ("undelivered", strings late); ("faults", strings lines) ] @ needs @ agents))

let main words =
  let asked = parse { dir = "."; at = None; changed = []; event = false; undelivered = false; needs = false; agents = false; worked = []; faults = false } words in
  match Result.bind asked (fun a -> Result.bind (Project.load a.dir) (fun p -> answer p a)) with
  | Ok said -> print_endline (Jx.to_line said); 0
  | Error e -> prerr_endline ("p8b: " ^ e); 2
