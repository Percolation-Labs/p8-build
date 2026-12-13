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

(* The minutes left on a hold's lease: [Some (Some m)] while it runs, [Some None] when it has not started to run
   because its holder was never heard from on that card, [None] once it has run out. A sign that lies ahead of [now],
   a scratch file copied with its own time, counts as heard from just now. *)
let left (seen : seen) ~(now : float) ~(term : float) (h : hold) : float option option =
  match last_heard seen ~holder:h.holder ~card:h.card with
  | None -> Some None
  | Some last ->
      let quiet = Float.max 0. ((now -. last) /. 60.) in
      if quiet > term then None else Some (Some (term -. quiet))

let in_the_way (holds : hold list) ~(card : string) (modules : string list) : hold list =
  List.concat_map (fun m -> List.filter (fun h -> h.module_ = m && h.card <> card) holds) modules

let ask ~(now : float) ~(term_minutes : int) (seen : seen) ~(holds : hold list) ~(card : string)
    ~(modules : string list) : verdict =
  let term = float_of_int term_minutes in
  let found = in_the_way holds ~card modules in
  let running = List.filter_map (fun h -> Option.map (fun m -> (h, m)) (left seen ~now ~term h)) found in
  if found = [] then Granted
  else if running <> [] then Refused running
  else Taken_over (List.map (fun h -> (h, if closable seen h.card then Closed else Handed_back)) found)
