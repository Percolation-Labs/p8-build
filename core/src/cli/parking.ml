open Resolving

type ask = { p : Project.t; card : string; agent : string option; why : string; open_ : bool; worked : (string * float) list; tool : string option }

let usage = ("park", "park <card> --why W [--agent A] [--open]: take a card off the board onto the roadmap, or with --open hand a card in hand back to the board")
let status_word = function Card_types.Open -> "open" | Doing -> "doing" | Waiting -> "waiting" | Done -> "done" | Parked -> "parked"

let written a (blob, (c : Card_types.card)) body say =
  match Board.write_card ~follow:[ State.follower ~worked:a.worked a.p ] a.p.repo ~project:a.p.schematic.name ~blob:(Some blob) c
          { Board.author = Option.value a.agent ~default:"p8"; body; say } with
  | Ok true -> ()
  | Ok false -> raise (Stop (sprintf "p8: the card %s changed while it was handed back, try again" a.card))
  | Error e -> raise (Stop ("p8: " ^ e))

let synced a = ignore (Ground.sync a.p ~tool:a.tool)

(* What a card handed back still has open, for whoever takes it next, and the files whose leases it keeps. *)
let what_stays (a : ask) (c : Card_types.card) =
  (match List.map fst (Ledger.read a.p a.card) with
   | [] -> () | still -> Printf.printf "%d file(s) stay open in its scratch space for whoever takes it next: %s.\n" (List.length still) (String.concat ", " (List.sort compare still)));
  match List.sort compare (Option.value c.files ~default:[]) with
  | [] -> ()
  | kept -> Printf.printf "the card keeps its file leases on %s, so nothing it put is left with no owner. Whoever claims it next commits them; another card that opens one carries what was put in it.\n" (String.concat ", " kept)

let left_open a =
  match Ledger.read a.p a.card with
  | [] -> ()
  | book -> Printf.printf "%d files are still open in the scratch space of the agent before you, untouched in the shared folder: %s\n" (List.length book) (Ledger.space a.p a.card)

(* Anyone but the holder waits while the holder is inside a step it declared, or gave a sign within flow.card_minutes. *)
let refuse_while_heard (a : ask) (seen : Lease.seen) ~now holder quiet =
  (match Lease.declared seen ~holder ~card:a.card with
   | Some s when now < s.declared +. (60. *. Float.min s.minutes Lease.step_cap) ->
       raise (Stop (sprintf "p8: %s holds %s and declared a step on it that has not passed. A declared step holds the card to its end, within 100 minutes: p8 claim of one of its modules says when it runs out." holder a.card))
   | _ -> ());
  let limit = Settings.number a.p.config "flow.card_minutes" in
  Option.iter (fun q -> if q <= float_of_int limit then
      raise (Stop (sprintf "p8: %s holds %s and gave a sign %.1f minutes ago, inside the %d of flow.card_minutes. A card is handed back by its holder, or by anyone once its holder has gone silent past that: p8 status measures it." holder a.card q limit))) quiet

let back_of (seen : Lease.seen) ~now ~holder (a : ask) by : Card_types.handback =
  let quiet = Option.map (fun t -> Float.round ((now -. t) /. 60. *. 10.) /. 10.) (Lease.last_heard seen ~holder ~card:a.card) in
  let flash = List.find_opt (fun (f : Flash_types.flash) -> f.agent = holder && f.card = a.card) seen.flashes in
  { held_by = holder; by; why = a.why; silent_minutes = quiet; step = Option.map (fun (f : Flash_types.flash) -> f.step) flash;
    of_ = Option.map (fun (f : Flash_types.flash) -> f.of_) flash; note = Option.map (fun (f : Flash_types.flash) -> f.note) flash }

(* Hand a card back to the board: by its holder at any time, by anyone once the holder has given no sign past flow.card_minutes. *)
let hand_back a (blob, (c : Card_types.card)) =
  let by = match a.agent with Some w -> w | None -> raise (Stop "p8: say who hands the card back: --agent <you>") in
  let holder = match (c.status, c.owner) with Card_types.Doing, Some h -> h | _ -> raise (Stop (sprintf "p8: nobody holds %s, so there is nothing to hand back. It is %s." a.card (status_word c.status))) in
  let now, seen = match Result.bind (Clock.now ()) (fun now -> Result.map (fun (seen, _) -> (now, seen)) (Ground.read_board a.p a.worked)) with Ok x -> x | Error e -> raise (Stop ("p8: " ^ e)) in
  let back = back_of seen ~now ~holder a by in
  if by <> holder then refuse_while_heard a seen ~now holder back.silent_minutes;
  let c = { c with handed_back = Some back; status = Card_types.Open; owner = None; resumed = None; waits_on = None; waits_why = None } in
  written a (blob, c) (Event_types.Handed_back { agent = by; card = a.card; held_by = holder; by; why = a.why; silent_minutes = back.silent_minutes; step = back.step; of_ = back.of_; note = back.note })
    (sprintf "%s handed %s back, held by %s" by a.card holder);
  what_stays a c;
  synced a;
  Printf.printf "%s is back on the board: open, with no holder, and the modules %s free. %s held it and left it at %s. A hand-back is no fault by itself; the card now waits for an agent. Put the next one on it: p8 claim %s --agent <agent>\n"
    a.card (match c.surface with [] -> "it names" | s -> String.concat ", " s) holder (Claiming.step_of back) a.card;
  left_open a

(* Take a card off the board, onto the roadmap; one in hand stays, and is handed back with --open. *)
let park a =
  match Board.read_card a.p.repo ~project:a.p.schematic.name a.card with
  | Error e -> raise (Stop ("p8: " ^ e))
  | Ok None -> raise (Stop ("p8: no such card " ^ a.card))
  | Ok (Some read) when a.open_ -> hand_back a read
  | Ok (Some (_, c)) when c.status = Card_types.Doing ->
      raise (Stop (sprintf "p8: %s holds that card. It is in progress, so it stays on the board. If its holder has stopped, hand the card back: p8 park %s --open --agent <you> --why \"...\"" (Option.value c.owner ~default:"") a.card))
  | Ok (Some (blob, c)) ->
      written a (blob, { c with status = Card_types.Parked; owner = None }) (Event_types.Parked { card = a.card; why = a.why }) (sprintf "card %s moved to the roadmap" a.card);
      synced a;
      Printf.printf "parked %s. p8 status --parked lists it with the reason it waits.\n" a.card

let main words =
  let words = if List.mem "--agent" words then words else words @ [ "--agent"; "" ] in
  match Claiming.split ~opts:[ "--why" ] ~flags:[ "--open" ] words with
  | Error e -> prerr_endline ("p8b: " ^ e); 2
  | Ok (own, flags, t) -> (
      match List.assoc_opt "--why" own with
      | None -> prerr_endline "p8b: say why: p8b park <card> --why W [--agent A] [--open]"; 2
      | Some why ->
          let a = { p = t.p; card = t.card; agent = (if t.agent = "" then None else Some t.agent); why; open_ = flags <> []; worked = t.worked; tool = Some t.entry } in
          (try park a; 0 with Stop said -> flush stdout; prerr_endline said; 1))
