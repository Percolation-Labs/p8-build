type hold = { module_ : string; card : string; holder : string }

type seen = { events : Git.event list; flashes : Jx.t list; worked : (string * float) list; carried : string list }

type outcome = Handed_back | Closed

type verdict = Granted | Taken_over of (hold * outcome) list | Refused of (hold * float option) list

let holds_of (c : Jx.t) : hold list =
  match (Jx.str_opt c "status", Jx.str_opt c "owner") with
  | Some "doing", Some holder when holder <> "" ->
      let card = Jx.str c "id" in
      List.map (fun m -> { module_ = m; card; holder }) (Jx.strings c "surface")
  | _ -> []

let holds (cards : Jx.t list) : hold list =
  List.concat_map holds_of cards |> List.sort (fun a b -> compare (a.card, a.module_) (b.card, b.module_))

let flash_time (holder : string) (card : string) (f : Jx.t) : float option =
  if Jx.str_opt f "agent" = Some holder && Jx.str_opt f "card" = Some card then Jx.float_opt f "t" else None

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

let in_the_way (holds : hold list) ~(card : string) (modules : string list) : hold list =
  List.concat_map (fun m -> List.filter (fun h -> h.module_ = m && h.card <> card) holds) modules

let running (seen : seen) ~(now : float) ~(term : float) ~(cap : float) (h : hold) : (hold * float option) option =
  match left seen ~now ~term ~cap h with Runs_for m -> Some (h, Some m) | Not_started -> Some (h, None) | Run_out -> None

let ask ?step_cap_minutes ~(now : float) ~(term_minutes : int) (seen : seen) ~(holds : hold list) ~(card : string)
    ~(modules : string list) : verdict =
  let term = float_of_int term_minutes in
  let cap = float_of_int (Option.value step_cap_minutes ~default:(4 * term_minutes)) in
  let found = in_the_way holds ~card modules in
  let still = List.filter_map (running seen ~now ~term ~cap) found in
  if found = [] then Granted
  else if still <> [] then Refused still
  else Taken_over (List.map (fun h -> (h, if closable seen h.card then Closed else Handed_back)) found)
