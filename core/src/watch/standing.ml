type state = Working | Blocked | Silent

type spent = { staffed : float option; machine : float; worked : float }

type hand = {
  holder : string; card : Card_types.card; state : state; reason : string option; claimed : float option;
  flash : Flash_types.flash option; words : string option; quiet : float option; in_hand : float option; spent : spent;
}

type closed = { by : string; closed : string; ago : float; took : float option; spent : spent }

let sprintf = Printf.sprintf
let tenth x = float_of_string (sprintf "%.1f" x)
let minutes ~since now = tenth ((now -. since) /. 60.)
let limit (m : Moment.t) = Settings.number m.project.config "flow.card_minutes"

let last pick events = List.fold_left (fun found e -> match pick e with Some _ as it -> it | None -> found) None events
let newest times = List.fold_left (fun best t -> match best with Some b when b >= t -> best | _ -> Some t) None times

let doing (m : Moment.t) =
  let held (c : Card_types.card) = match (c.status, c.owner) with Doing, Some o when o <> "" -> Some (o, c) | _ -> None in
  List.filter_map held m.cards |> List.sort (fun (_, (a : Card_types.card)) (_, (b : Card_types.card)) -> compare a.id b.id)

(* What a refused open or put still waits on: the file or the contract it asked for, while another card holds it. *)
let refused hands agent (e : Git.event) =
  let holds thing column = List.find_map (fun (o, c) -> if o <> agent && List.mem thing (Option.value (column c) ~default:[]) then Some o else None) hands in
  let file p = Option.map (sprintf "the file %s is held by %s" p) (holds p (fun (c : Card_types.card) -> c.files)) in
  let contract k = Option.map (sprintf "the contract of %s is held by %s" k) (holds k (fun (c : Card_types.card) -> c.contract)) in
  match (Jx.str_opt e.json "path", Jx.str_opt e.json "module") with
  | Some p, _ -> file p
  | None, Some k -> contract k
  | None, None -> None

(* What an agent asked for since it took its card and still waits on, the newest last. A refusal before its latest
   granted lease no longer blocks it: it went on with other work. *)
let waits (m : Moment.t) needs hands ~agent ~since =
  let mine kind = List.filter (fun (e : Git.event) -> Git.kind_name e.kind = kind && e.agent = Some agent) m.events in
  let asked (n : Needs.t) =
    if n.agent = agent && n.t >= since && Needs.waited_on n then
      Some (n.t, sprintf "its need on %s is unanswered" (Option.value n.path ~default:"no named file"))
    else None in
  let moved = List.fold_left (fun t (e : Git.event) -> Float.max t e.t) since (mine "lease") in
  let stopped (e : Git.event) = if e.t < moved then None else Option.map (fun why -> (e.t, why)) (refused hands agent e) in
  List.sort compare (List.filter_map asked needs @ List.filter_map stopped (mine "occupied"))

(* The runs of the tool that belong to one card: those that name it, and those that name none but were made by its
   holder while the card was in hand. *)
let spent (m : Moment.t) ~card ~agent ~claimed ~until =
  let secs key (e : Git.event) = Option.value (Jx.float_opt e.json key) ~default:0. in
  let cost (e : Git.event) =
    let here = e.card = Some card in
    let held = e.card = None && e.agent = Some agent && match claimed with Some c -> c <= e.t && e.t <= until | None -> false in
    match Git.kind_name e.kind with
    | "test" | "verified" | "taken_back" when here || held -> secs "secs" e
    | "commit" when here -> secs "waited" e
    | _ -> 0.
  in
  let opened (e : Git.event) = if e.card = Some card && List.mem (Git.kind_name e.kind) [ "open"; "rebox" ] then Some e.t else None in
  let machine = List.fold_left (fun sum e -> sum +. cost e) 0. m.events in
  let hand = match claimed with Some c -> until -. c | None -> 0. in
  let staffed = match (claimed, List.find_map opened m.events) with Some c, Some o -> Some (minutes ~since:o c) | _ -> None in
  { staffed; machine = tenth (machine /. 60.); worked = tenth ((hand -. machine) /. 60.) }

let claims ?agent card (e : Git.event) =
  if e.kind = Git.Claim && e.card = Some card && (agent = None || e.agent = agent) then Some e.t else None

let in_hand (m : Moment.t) needs =
  let hands = doing m in
  let seen = { Lease.events = m.events; flashes = m.flashes; worked = m.worked; carried = [] } in
  let one (holder, (card : Card_types.card)) =
    let claimed = last (claims ~agent:holder card.id) m.events in
    let waits = waits m needs hands ~agent:holder ~since:(Option.value claimed ~default:0.) in
    let asked = last Option.some waits in
    let heard = newest (Option.to_list (Lease.last_heard seen ~holder ~card:card.id) @ List.map fst (Option.to_list asked)) in
    let silent = match heard with Some t -> (m.now -. t) /. 60. > float_of_int (limit m) | None -> true in
    let state = match asked with Some (t, _) when silent || heard = Some t -> Blocked | _ -> if silent then Silent else Working in
    { holder; card; state; reason = Option.map snd asked; claimed;
      flash = List.find_opt (fun (f : Flash_types.flash) -> f.agent = holder && f.card = card.id) m.flashes;
      words = Watch_stopped.words seen ~holder ~card:card.id;
      quiet = Option.map (fun since -> minutes ~since m.now) heard; in_hand = Option.map (fun since -> minutes ~since m.now) claimed;
      spent = spent m ~card:card.id ~agent:holder ~claimed ~until:m.now }
  in
  List.map one hands

let closed (m : Moment.t) ~by (e : Git.event) =
  let card = Option.value e.card ~default:"" in
  let claimed = last (claims card) m.events in
  { by; closed = card; ago = minutes ~since:e.t m.now; took = Option.map (fun since -> minutes ~since e.t) claimed;
    spent = spent m ~card ~agent:by ~claimed ~until:e.t }

let no_sign m hands =
  let line h =
    if h.state <> Silent then None
    else
      let quiet = match h.quiet with Some q -> sprintf "%.0f" (Float.trunc q) | None -> "any" in
      Some (sprintf "fault line: the card %s is in the hands of %s, with no sign from %s for %s minutes, past the %d of flow.card_minutes. \
                     Nothing says it is being worked on. Edits in a scratch space are seen only on the machine they are made on."
              h.card.id h.holder h.holder quiet (limit m)) in
  List.filter_map line hands
