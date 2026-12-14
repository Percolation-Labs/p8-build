let ( let* ) = Result.bind

let usage = ("waits", "waits [--at COMMIT] [--changed PATH=BLOB]... [--event] [--undelivered] [--needs] [--agents] [--worked CARD=SECONDS,...]: what waits on somebody at a board commit, one line of JSON")

type ask = { dir : string; at : string option; changed : (string * string) list; event : bool; undelivered : bool; needs : bool; agents : bool; worked : (string * float) list }

let rec parse a = function
  | [] -> Ok a
  | "--project" :: dir :: rest -> parse { a with dir } rest
  | "--at" :: at :: rest -> parse { a with at = Some at } rest
  | "--event" :: rest -> parse { a with event = true } rest
  | "--undelivered" :: rest -> parse { a with undelivered = true } rest
  | "--needs" :: rest -> parse { a with needs = true } rest
  | "--agents" :: rest -> parse { a with agents = true } rest
  | "--worked" :: said :: rest -> let* worked = Asking.worked said in parse { a with worked } rest
  | "--changed" :: pair :: rest when String.contains pair '=' ->
      let cut = String.rindex pair '=' in
      parse { a with changed = (String.sub pair 0 cut, String.sub pair (cut + 1) (String.length pair - cut - 1)) :: a.changed } rest
  | word :: _ -> Error ("unknown or incomplete option " ^ word)

let words (m : Moment.t) =
  let seen = { Lease.events = m.events; flashes = m.flashes; worked = m.worked; carried = [] } in
  let word (c : Card_types.card) =
    match (c.status, c.owner) with
    | Doing, Some holder -> Option.map (fun w -> (c.id, `String w)) (Watch_stopped.words seen ~holder ~card:c.id)
    | _ -> None
  in
  List.filter_map word m.cards

let answer (p : Project.t) a =
  let event = if a.event then Some (In_channel.input_all stdin) else None in
  let* m = Moment.read p ~at:a.at ~changed:a.changed ~event ~worked:a.worked in
  let* found = if a.needs || a.agents then Needs.read m else Ok [] in
  let needs = if a.needs then [ ("needs", `List (List.map Needs.to_json found)) ] else [] in
  let agents = if a.agents then Roster.to_json m (Roster.read m found) else [] in
  let limit = Watch_stopped.flow p "card_minutes" 10 and now = m.now in
  let drawn = List.map (fun c -> Jx.str c "id") (Jx.list p.schematic.raw "cards") in
  let late = if a.undelivered then Watch_undelivered.(faults p ~now ~limit (waiting m.events m.cards)) else [] in
  let strings l = `List (List.map (fun s -> `String s) l) in
  Ok (`Assoc ([ ("idle", strings Watch_idle.(overdue ~now ~limit (free ~drawn m.events m.cards))); ("words", `Assoc (words m)); ("undelivered", strings late) ] @ needs @ agents))

let main words =
  let asked = parse { dir = "."; at = None; changed = []; event = false; undelivered = false; needs = false; agents = false; worked = [] } words in
  match Result.bind asked (fun a -> Result.bind (Project.load a.dir) (fun p -> answer p a)) with
  | Ok said -> print_endline (Jx.to_line said); 0
  | Error e -> prerr_endline ("p8b: " ^ e); 2
