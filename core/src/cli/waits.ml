let ( let* ) = Result.bind

let usage = ("waits", "waits [--at COMMIT] [--changed PATH=BLOB]... [--event] [--undelivered]: what waits on somebody at a board commit, one line of JSON")

type ask = { dir : string; at : string option; changed : (string * string) list; event : bool; undelivered : bool }

let rec parse a = function
  | [] -> Ok a
  | "--project" :: dir :: rest -> parse { a with dir } rest
  | "--at" :: at :: rest -> parse { a with at = Some at } rest
  | "--event" :: rest -> parse { a with event = true } rest
  | "--undelivered" :: rest -> parse { a with undelivered = true } rest
  | "--changed" :: pair :: rest when String.contains pair '=' ->
      let cut = String.rindex pair '=' in
      parse { a with changed = (String.sub pair 0 cut, String.sub pair (cut + 1) (String.length pair - cut - 1)) :: a.changed } rest
  | word :: _ -> Error ("unknown or incomplete option " ^ word)

(* The cards as the commit leaves them: those it stands on, and on top each card file it changes. *)
let cards (p : Project.t) a =
  let project = p.schematic.name in
  let* held = Board.cards_at p.repo ~project a.at in
  let put all (path, blob) =
    let* all = all in
    let id = Filename.remove_extension (Filename.basename path) in
    if path <> Board.card_path ~project id then Ok all
    else
      let* card = Result.bind (Result.bind (Board_git.cat p.repo blob) Jx.parse) Card_types.card_of_json in
      Ok (card :: List.filter (fun (c : Card_types.card) -> c.id <> id) all)
  in
  List.fold_left put (Ok held) a.changed

let events (p : Project.t) a =
  let* held = match a.at with None -> Ok [] | Some at -> Git.events_at p.repo ~project:p.schematic.name at in
  if a.event then Result.map (fun e -> held @ [ e ]) (Git.parse_event (In_channel.input_all stdin)) else Ok held

let words (p : Project.t) events (cards : Card_types.card list) =
  match List.filter_map (fun (c : Card_types.card) -> if c.status = Doing then Option.map (fun o -> (c.id, o)) c.owner else None) cards with
  | [] -> Ok []
  | hands ->
      let* flashes = Board.latest_flashes p.repo ~project:p.schematic.name in
      let seen = { Lease.events; flashes; worked = []; carried = [] } in
      Ok (List.filter_map (fun (card, holder) -> Option.map (fun w -> (card, `String w)) (Watch_stopped.words seen ~holder ~card)) hands)

let answer (p : Project.t) a =
  let* now = Clock.now () in
  let* cards = cards p a in
  let* events = events p a in
  let* words = words p events cards in
  let limit = Watch_stopped.flow p "card_minutes" 10 in
  let drawn = List.map (fun c -> Jx.str c "id") (Jx.list p.schematic.raw "cards") in
  let late = if a.undelivered then Watch_undelivered.(faults p ~now ~limit (waiting events cards)) else [] in
  let strings l = `List (List.map (fun s -> `String s) l) in
  Ok (`Assoc [ ("idle", strings Watch_idle.(overdue ~now ~limit (free ~drawn events cards))); ("words", `Assoc words); ("undelivered", strings late) ])

let main words =
  let asked = parse { dir = "."; at = None; changed = []; event = false; undelivered = false } words in
  match Result.bind asked (fun a -> Result.bind (Project.load a.dir) (fun p -> answer p a)) with
  | Ok said -> print_endline (Jx.to_line said); 0
  | Error e -> prerr_endline ("p8b: " ^ e); 2
