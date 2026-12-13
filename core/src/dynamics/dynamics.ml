type by = Holder | Other | Anyone
type place = Opens | Within | Closes
type bound = Lease_running | Lease_run_out

type step = { name : string; kinds : Git.kind list; by : by; place : place; needs : step list; bound : bound option }
type sequence = { title : string; steps : step list }

let claim = { name = "claim"; kinds = [ Git.Claim ]; by = Holder; place = Opens; needs = []; bound = None }

let lifecycle =
  let put = { name = "put"; kinds = [ Git.Put ]; by = Holder; place = Within; needs = []; bound = None } in
  let verified = { put with name = "verified"; kinds = [ Git.Verified ]; needs = [ put ] } in
  let commit = { put with name = "commit"; kinds = [ Git.Commit ]; needs = [ verified ] } in
  let done_ = { put with name = "done"; kinds = [ Git.Done ]; by = Anyone; place = Closes; needs = [ verified; commit ] } in
  let back = { put with name = "handed back"; kinds = [ Git.Handed_back ]; by = Anyone; place = Closes } in
  { title = "card lifecycle"; steps = [ claim; put; verified; commit; done_; back ] }

let handover =
  let refused = { name = "ask refused"; kinds = [ Git.Occupied; Git.Extend ]; by = Other; place = Within; needs = []; bound = Some Lease_running } in
  let taken = { refused with name = "taken over"; kinds = [ Git.Handed_back; Git.Done ]; place = Closes; bound = Some Lease_run_out } in
  let given = { taken with name = "given up by its holder"; by = Holder; bound = None } in
  { title = "lease handover"; steps = [ claim; refused; taken; given ] }

let declared = [ lifecycle; handover ]

type moment = { step : string; t : float; actor : string }

type escape =
  | Unopened of string
  | Too_early of { step : string; needs : string }
  | Lease_had_run_out of { step : string; quiet : float }
  | Lease_still_ran of { step : string; quiet : float option }

type fault = { at : float; actor : string; escape : escape }
type verdict = Fits of string | Running of string | Escaped of fault
type instance = { sequence : string; card : string; holder : string; opened : float; moments : moment list; verdict : verdict }
type report = { instances : instance list; unread : (float * string) list }

(* What one event does to a holding: the card it is about, the agent holding that card, and who recorded it. *)
type act = { t : float; kind : Git.kind; card : string; holder : string; actor : string }

let own (e : Git.event) ~agent ~card = Some { t = e.t; kind = e.kind; card; holder = agent; actor = agent }
let others (e : Git.event) ~actor ~card ~holder = Some { t = e.t; kind = e.kind; card; holder; actor }

(* The parse at the edge: each event is read once, through the global type, into the holding it is about. A card closed
   for a silent holder by the next asker is that holder's holding, ended by another: a lease taken over. *)
let act_of (e : Git.event) (body : Event_types.event_body) : act option =
  match body with
  | Done { card; held_by = Some holder; by = Some by; _ } when by <> holder -> others e ~actor:by ~card ~holder
  | Claim { agent; card } | Done { agent; card; _ } -> own e ~agent ~card
  | Commit { agent; card; _ } | Put { agent; card; _ } -> own e ~agent ~card
  | Verified { agent; card = Some card; _ } -> own e ~agent ~card
  | Occupied { agent; card; holder; _ } -> others e ~actor:agent ~card ~holder
  | Extend { agent; card; granted = true; _ } -> own e ~agent ~card
  | Extend { agent; granted = false; other = Some card; holder = Some holder; _ } -> others e ~actor:agent ~card ~holder
  | Handed_back { card; held_by; by; _ } -> others e ~actor:by ~card ~holder:held_by
  | _ -> None

module Key = struct
  type t = { card : string; agent : string }

  let compare = compare
end

module Heard = Map.Make (Key)

type holding = { sequence : string; card : string; holder : string }

module Holdings = Map.Make (struct
  type t = holding

  let compare = compare
end)

(* An instance still open: its latest moment, the ones before it newest first, and its first fault if it has one. *)
type open_ = { latest : moment; earlier : moment list; first : fault option }

type state = { heard : float Heard.t; opened : open_ Holdings.t; closed : instance list }

let fits_by (s : step) (a : act) =
  match s.by with Holder -> a.actor = a.holder | Other -> a.actor <> a.holder | Anyone -> true

let step_of (q : sequence) (a : act) = List.find_opt (fun s -> List.mem a.kind s.kinds && fits_by s a) q.steps

let quiet heard ~term (a : act) =
  let minutes = Option.map (fun last -> (a.t -. last) /. 60.) (Heard.find_opt { Key.card = a.card; agent = a.holder } heard) in
  (minutes, match minutes with Some m -> m > term | None -> false)

(* Why a step does not fit at this point of its instance, if it does not: a step it needs first, then its time. *)
let misfit heard ~term (o : open_) (s : step) (a : act) : escape option =
  let seen n = List.exists (fun (m : moment) -> m.step = n) (o.latest :: o.earlier) in
  match List.find_opt (fun n -> not (seen n.name)) s.needs, s.bound with
  | Some n, _ -> Some (Too_early { step = s.name; needs = n.name })
  | None, None -> None
  | None, Some bound -> (
      match (bound, quiet heard ~term a) with
      | Lease_running, (Some m, true) -> Some (Lease_had_run_out { step = s.name; quiet = m })
      | Lease_run_out, (m, false) -> Some (Lease_still_ran { step = s.name; quiet = m })
      | Lease_running, (_, _) | Lease_run_out, (_, true) -> None)

let instance (h : holding) (o : open_) verdict =
  let moments = List.rev (o.latest :: o.earlier) in
  let opened = match moments with m :: _ -> m.t | [] -> o.latest.t in
  { sequence = h.sequence; card = h.card; holder = h.holder; opened; moments; verdict }

let moment (s : step) (a : act) = { step = s.name; t = a.t; actor = a.actor }

(* A step inside an open instance: it is kept, its first misfit is kept, and a closing step ends the instance. *)
let advance st ~term h (o : open_) (s : step) (a : act) =
  let fault = Option.map (fun escape -> { at = a.t; actor = a.actor; escape }) (misfit st.heard ~term o s a) in
  let o = { latest = moment s a; earlier = o.latest :: o.earlier; first = (match o.first with Some _ -> o.first | None -> fault) } in
  match s.place with
  | Opens | Within -> { st with opened = Holdings.add h o st.opened }
  | Closes ->
      let verdict = match o.first with Some f -> Escaped f | None -> Fits s.name in
      { st with opened = Holdings.remove h st.opened; closed = instance h o verdict :: st.closed }

let take st ~term (q : sequence) (a : act) =
  match step_of q a with
  | None -> st
  | Some s -> (
      let h = { sequence = q.title; card = a.card; holder = a.holder } in
      match (Holdings.find_opt h st.opened, s.place) with
      | Some o, _ -> advance st ~term h o s a
      | None, Opens -> { st with opened = Holdings.add h { latest = moment s a; earlier = []; first = None } st.opened }
      | None, (Within | Closes) ->
          let f = { at = a.t; actor = a.actor; escape = Unopened s.name } in
          let o = { latest = moment s a; earlier = []; first = Some f } in
          { st with closed = instance h o (Escaped f) :: st.closed })

let heard_from st (e : Git.event) =
  match (e.agent, e.card) with
  | Some agent, Some card -> { st with heard = Heard.add { Key.card; agent } e.t st.heard }
  | _ -> st

let running h (o : open_) = instance h o (match o.first with Some f -> Escaped f | None -> Running o.latest.step)

let check ~term_minutes sequences (events : Git.event list) =
  let term = float_of_int term_minutes in
  let one (st, unread) (e : Git.event) =
    match Event_types.event_of_json e.json with
    | Error why -> (heard_from st e, (e.t, why) :: unread)
    | Ok typed ->
        let st = match act_of e typed.body with Some a -> List.fold_left (fun st q -> take st ~term q a) st sequences | None -> st in
        (heard_from st e, unread)
  in
  let start = { heard = Heard.empty; opened = Holdings.empty; closed = [] } in
  let st, unread = List.fold_left one (start, []) events in
  let still = Holdings.fold (fun h o acc -> running h o :: acc) st.opened [] in
  let all = List.rev_append st.closed still in
  { instances = List.stable_sort (fun (a : instance) (b : instance) -> compare a.opened b.opened) all; unread = List.rev unread }

let escape_words = function
  | Unopened step -> Printf.sprintf "%s with no claim open for that card and holder" step
  | Too_early { step; needs } -> Printf.sprintf "%s came before any %s" step needs
  | Lease_had_run_out { step; quiet } -> Printf.sprintf "%s while the holder had been silent %.0f minutes, past the term" step quiet
  | Lease_still_ran { step; quiet = Some q } -> Printf.sprintf "%s while the holder had been silent only %.0f minutes, inside the term" step q
  | Lease_still_ran { step; quiet = None } -> Printf.sprintf "%s of a holder never heard from on the card" step
