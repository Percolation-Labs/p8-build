type thing = File of string | Contract of string

type by = In_hand | Kept

type hold = { thing : thing; card : string; holder : string; by : by }

type seen = { events : Git.event list; flashes : Flash_types.flash list; worked : (string * float) list; carried : string list }

type outcome = Handed_back | Closed | Carried

type verdict = Granted | Taken_over of (hold * outcome) list | Refused of (hold * float option) list

let listed = Option.value ~default:[]

(* What a card holds: in hand, its files and its contracts; handed back open, the files it kept; otherwise nothing. *)
let holds_of (c : Card_types.card) : hold list =
  let make by holder thing = { thing; card = c.id; holder; by } in
  let files = List.map (fun p -> File p) (listed c.files) in
  match (c.status, c.owner, c.handed_back) with
  | Card_types.Doing, Some holder, _ when holder <> "" ->
      List.map (make In_hand holder) (files @ List.map (fun m -> Contract m) (listed c.contract))
  | Card_types.Open, _, Some (b : Card_types.handback) -> List.map (make Kept b.held_by) files
  | (Card_types.Doing | Open | Waiting | Done | Parked), _, _ -> []

let holds (cards : Card_types.card list) : hold list =
  List.concat_map holds_of cards |> List.sort (fun a b -> compare (a.card, a.thing) (b.card, b.thing))

let flash_time (holder : string) (card : string) (f : Flash_types.flash) : float option =
  if f.agent = holder && f.card = card then Some f.t else None

let last_heard (seen : seen) ~(holder : string) ~(card : string) : float option =
  let said = List.filter_map (fun (e : Git.event) -> if e.agent = Some holder && e.card = Some card then Some e.t else None) seen.events in
  let flashed = List.filter_map (flash_time holder card) seen.flashes in
  let worked = List.filter_map (fun (k, t) -> if k = card then Some t else None) seen.worked in
  List.fold_left (fun best t -> match best with Some b when b >= t -> best | _ -> Some t) None (said @ flashed @ worked)

let closable (seen : seen) (card : string) : bool =
  List.mem card seen.carried
  && List.exists (fun (e : Git.event) -> e.kind = Git.Verified && e.card = Some card) seen.events

type step = { declared : float; minutes : float }

let step_of (holder : string) (card : string) (e : Git.event) : step option =
  match (e.kind, Jx.float_opt e.json "minutes") with
  | Git.Progress, Some minutes when e.agent = Some holder && e.card = Some card && minutes > 0. -> Some { declared = e.t; minutes }
  | _ -> None

let declared (seen : seen) ~(holder : string) ~(card : string) : step option =
  List.fold_left (fun newest e -> match step_of holder card e with Some s -> Some s | None -> newest) None seen.events

type left = Runs_for of float | Not_started | Run_out

(* A sign that lies ahead of [now], a scratch file copied with its own time, counts as heard from just now. A declared
   step holds the lease until it has passed, but never past [cap] minutes from when it was declared. *)
let left (seen : seen) ~(now : float) ~(term : float) ~(cap : float) (h : hold) : left =
  match last_heard seen ~holder:h.holder ~card:h.card with
  | None -> Not_started
  | Some last ->
      let by_silence = term -. Float.max 0. ((now -. last) /. 60.) in
      let step_ends (s : step) = ((s.declared -. now) /. 60.) +. Float.min s.minutes cap in
      let by_step = Option.fold ~none:by_silence ~some:step_ends (declared seen ~holder:h.holder ~card:h.card) in
      let minutes = Float.max by_silence by_step in
      if minutes < 0. then Run_out else Runs_for minutes

let in_the_way (holds : hold list) ~(card : string) (things : thing list) : hold list =
  List.concat_map (fun t -> List.filter (fun h -> h.thing = t && h.card <> card) holds) things

let running (seen : seen) ~(now : float) ~(term : float) ~(cap : float) (h : hold) : (hold * float option) option =
  match (h.by, left seen ~now ~term ~cap h) with
  | Kept, _ | In_hand, Run_out -> None
  | In_hand, Runs_for m -> Some (h, Some m)
  | In_hand, Not_started -> Some (h, None)

let outcome (seen : seen) (h : hold) : outcome =
  match h.by with Kept -> Carried | In_hand -> if closable seen h.card then Closed else Handed_back

let ask ?step_cap_minutes ~(now : float) ~(term_minutes : int) (seen : seen) ~(holds : hold list) ~(card : string)
    ~(things : thing list) : verdict =
  let term = float_of_int term_minutes in
  let cap = float_of_int (Option.value step_cap_minutes ~default:(4 * term_minutes)) in
  let found = in_the_way holds ~card things in
  let still = List.filter_map (running seen ~now ~term ~cap) found in
  if found = [] then Granted
  else if still <> [] then Refused still
  else Taken_over (List.map (fun h -> (h, outcome seen h)) found)
