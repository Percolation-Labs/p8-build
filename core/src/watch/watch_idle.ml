type spell = { card : string; opened : float; free : float }

(* The status an event leaves its card in, read off the raw event as the Python tool reads it, so an old one counts too. *)
let became (e : Git.event) : Card_types.status option =
  match Git.kind_name e.kind with
  | "open" | "handed_back" -> Some Open
  | "take" when Jx.bool e.json "opened" -> Some Open
  | "claim" -> Some Doing
  | "waiting" -> Some Waiting
  | "parked" -> Some Parked
  | "done" -> Some Done
  | _ -> None

(* status: the last one of each card and when it took it. left: when each last left an agent's hands. *)
type moves = { status : (string, Card_types.status * float) Hashtbl.t; left : (string, float) Hashtbl.t }

let moves (events : Git.event list) =
  let m = { status = Hashtbl.create 64; left = Hashtbl.create 64 } in
  let move (e : Git.event) =
    match (became e, Jx.str_opt e.json "card") with
    | Some now, Some card ->
        let was = Option.map fst (Hashtbl.find_opt m.status card) in
        let hands = Option.value was ~default:Card_types.Doing = Doing in
        if hands && now <> Doing && not (List.mem (Git.kind_name e.kind) [ "open"; "take" ]) then Hashtbl.replace m.left card e.t;
        if was <> Some now then Hashtbl.replace m.status card (now, e.t)
    | _ -> ()
  in
  List.iter move events;
  m

(* The founding cards as the Python tool knows them: all up to the acceptance, then the one that cuts the first cards. *)
let founding drawn =
  let rec upto = function [] -> [] | "6-acceptance" :: _ -> [ "6-acceptance"; "7-first-cards" ] | id :: rest -> id :: upto rest in
  if List.mem "6-acceptance" drawn then upto drawn else []

let rec before id = function [] -> [] | x :: _ when x = id -> [] | x :: rest -> x :: before id rest

let free ~drawn (events : Git.event list) (cards : Card_types.card list) =
  let m = moves events and began = match events with e :: _ -> e.t | [] -> 0. in
  let contract (c : Card_types.card) = Option.value c.contract ~default:[] in
  let order = founding drawn in
  let to_do id = List.exists (fun (c : Card_types.card) -> c.id = id && not (c.status = Done || c.status = Parked)) cards in
  let spell (c : Card_types.card) =
    let rivals = List.filter (fun (h : Card_types.card) -> h.id <> c.id && List.exists (fun k -> List.mem k (contract h)) (contract c)) cards in
    let earlier = if List.mem c.id order then before c.id order else [] in
    if c.status <> Open || List.exists (fun (h : Card_types.card) -> h.status = Doing) rivals || List.exists to_do earlier then None
    else
      let opened = match Hashtbl.find_opt m.status c.id with Some (_, t) -> t | None -> began in
      let gone = List.filter_map (fun (h : Card_types.card) -> Hashtbl.find_opt m.left h.id) rivals in
      let turns = List.filter_map (fun id -> match Hashtbl.find_opt m.status id with Some ((Done | Parked), t) -> Some t | _ -> None) earlier in
      Some { card = c.id; opened; free = List.fold_left Float.max opened (gone @ turns) }
  in
  List.filter_map spell cards

let minutes ~now t = (now -. t) /. 60.

let told ~now ~limit spells =
  let past share s = minutes ~now s.free > float_of_int limit *. share in
  if List.exists (past 1.) spells then List.partition (past 0.5) spells else ([], spells)

let overdue ~now ~limit spells =
  List.sort compare (List.filter_map (fun (s : spell) -> if minutes ~now s.free > float_of_int limit then Some s.card else None) spells)

let line ~now ~limit s =
  let whole t = Float.trunc (minutes ~now t) in
  let time =
    if s.free > s.opened then Printf.sprintf "free for %.0f minutes and open for %.0f" (whole s.free) (whole s.opened)
    else Printf.sprintf "open for %.0f minutes" (whole s.opened) in
  let past = if minutes ~now s.free > float_of_int limit then "past" else "soon past" in
  Printf.sprintf "idle: the card %s has been %s with nobody on it, %s the %d of flow.card_minutes. Put an agent on it, or park it with p8 park %s."
    s.card time past limit s.card
