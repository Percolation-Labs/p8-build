type card = { id : string; module_ : string; claimed_with : string list }

type refusal = { asker : string; asker_card : string; module_ : string; times : int; until : float; silent_minutes : float }

type release = Closed | Handed_back | Parked

type act =
  | Claimed
  | Verified
  | Committed of string
  | Last_sign of Git.kind
  | Lease_ran_out
  | Refused of refusal
  | Released of release
  | Granted of string

type ask = { from_ : string; to_ : string }
type step = { t : float; agent : string option; act : act; nodes : string list; asks : ask list }
type kind = Work | Quiet_holder
type instance = { kind : kind; card : string; holder : string; steps : step list }

let kinds = [ Quiet_holder; Work ]

module SMap = Map.Make (String)

let cards_of_board (files : Jx.t list) : card list =
  let card j id =
    let extended = Jx.strings j "extended" in
    { id; module_ = Jx.str ~default:id j "module"; claimed_with = List.filter (fun m -> not (List.mem m extended)) (Jx.strings j "surface") }
  in
  List.filter_map (fun j -> Option.map (card j) (Jx.str_opt j "id")) files

(* An event as the motifs read it, parsed once from the record. *)
type said =
  | Claim
  | Verifying
  | Committing of string
  | Extended of string
  | Asked of { wanted : string option; asker_card : string }
  | Release of release
  | Sign  (** any other event of an agent on a card *)

(* [on] is the card the event is about: for an ask, the card in the asker's way, which a refused extension names as
   [other] and an ask found occupied as [card]. *)
type ev = { at : float; by : string; on : string; kind : Git.kind; said : said }

let said_of (e : Git.event) : said =
  let wanted = Jx.str_opt e.json "module" in
  match (e.kind, Jx.field e.json "granted") with
  | Git.Claim, _ -> Claim
  | Git.Verified, _ -> Verifying
  | Git.Commit, _ -> Committing (Jx.str ~default:"" e.json "commit")
  | Git.Done, _ -> Release Closed
  | Git.Handed_back, _ -> Release Handed_back
  | Git.Parked, _ -> Release Parked
  | Git.Extend, `Bool true -> Extended (Option.value wanted ~default:"")
  | Git.Extend, `Bool false -> Asked { wanted; asker_card = Option.value e.card ~default:"" }
  | Git.Occupied, _ -> Asked { wanted; asker_card = Jx.str ~default:"" e.json "wanted" }
  | _ -> Sign

let ev_of (e : Git.event) : ev option =
  let refused = e.kind = Git.Extend && Jx.field e.json "granted" = `Bool false in
  let on = if refused then Jx.str_opt e.json "other" else e.card in
  Option.map (fun on -> { at = e.t; by = Option.value e.agent ~default:""; on; kind = e.kind; said = said_of e }) on

(* One card in hand, for the quiet holder: its claim, the holder's newest sign on it, and the steps of a quiet holder
   instance once one has begun, newest first. *)
type hand = { holder : string; claim : step; last : step; episode : step list }

(* A card's work under way: its claim, and the steps since, newest first. *)
type doing = { first : step; since : step list; committed : bool }

(* A quiet holder instance that ended, with the modules its askers have not yet been granted, as (asker, module). *)
type ended = { instance : instance; owed : (string * string) list }

type state = {
  cards : card SMap.t;
  held : string list SMap.t;
  work : doing SMap.t;
  quiet : hand SMap.t;
  ended : ended list;
  found : instance list;
}

let held s card = Option.value (SMap.find_opt card s.held) ~default:[]
let module_of s card = Option.map (fun (c : card) -> c.module_) (SMap.find_opt card s.cards)
let step s (e : ev) act = { t = e.at; agent = Some e.by; act; nodes = held s e.on; asks = [] }
let found s (i : instance) = { s with found = i :: s.found }

(* A grant pays what an ended instance owes the asker; the instance is found once nothing is owed. *)
let grant s (e : ev) modules =
  let pay (s, kept) (x : ended) =
    let paid, owed = List.partition (fun (asker, m) -> asker = e.by && List.mem m modules) x.owed in
    let granted m =
      let from_ = module_of s e.on in
      { (step s e (Granted m)) with nodes = Option.to_list from_ @ [ m ]; asks = List.map (fun f -> { from_ = f; to_ = m }) (Option.to_list from_) }
    in
    let steps = List.map (fun (_, m) -> granted m) paid in
    let x = { instance = { x.instance with steps = x.instance.steps @ steps }; owed } in
    if owed = [] then (found s x.instance, kept) else (s, x :: kept)
  in
  let s, kept = List.fold_left pay (s, []) s.ended in
  { s with ended = List.rev kept }

let claim s (e : ev) =
  let claimed_with = Option.fold ~none:[] ~some:(fun (c : card) -> c.claimed_with) (SMap.find_opt e.on s.cards) in
  let s = { s with held = SMap.add e.on claimed_with s.held } in
  let first = step s e Claimed in
  let s = grant s e claimed_with in
  { s with work = SMap.add e.on { first; since = []; committed = false } s.work;
    quiet = SMap.add e.on { holder = e.by; claim = first; last = first; episode = [] } s.quiet }

(* Any event of the holder on its card is a sign, and renews its lease. *)
let heard s (e : ev) =
  match SMap.find_opt e.on s.quiet with
  | Some h when h.holder = e.by -> { s with quiet = SMap.add e.on { h with last = step s e (Last_sign e.kind) } s.quiet }
  | Some _ | None -> s

let worked s (e : ev) act ~committed =
  let s = heard s e in
  match SMap.find_opt e.on s.work with
  | Some d -> { s with work = SMap.add e.on { d with since = step s e act :: d.since; committed = d.committed || committed } s.work }
  | None -> s

let extended s (e : ev) m =
  let s = match SMap.find_opt e.on s.quiet with
    | Some h when h.holder = e.by -> { s with held = SMap.add e.on (held s e.on @ [ m ]) s.held }
    | Some _ | None -> s
  in
  grant (heard s e) e [ m ]

(* A refusal joins the one before it when the same agent asked again for the same module. *)
let refused (h : hand) (e : ev) ~asker_card ~module_ ~from_ ~silent =
  let fresh = { asker = e.by; asker_card; module_; times = 1; until = e.at; silent_minutes = silent } in
  let ask = { t = e.at; agent = Some e.by; act = Refused fresh; nodes = Option.to_list from_ @ [ module_ ];
              asks = Option.fold ~none:[] ~some:(fun f -> [ { from_ = f; to_ = module_ } ]) from_ } in
  match h.episode with
  | ({ act = Refused r; _ } as last) :: rest when r.asker = e.by && r.module_ = module_ ->
      { last with act = Refused { r with times = r.times + 1; until = e.at } } :: rest
  | episode -> ask :: episode

(* An ask for a module of a card whose holder has been silent on it past the term. The first one begins a quiet
   holder instance with the claim, the holder's last sign and the moment its lease ran out. *)
let asked ~term s (e : ev) ~wanted ~asker_card =
  match SMap.find_opt e.on s.quiet with
  | Some h when h.holder <> e.by && (e.at -. h.last.t) /. 60. > term ->
      let module_ = Option.value wanted ~default:(Option.value (module_of s e.on) ~default:e.on) in
      let out = { h.last with t = h.last.t +. (term *. 60.); act = Lease_ran_out } in
      let begun = match h.episode with [] when h.last.t = h.claim.t -> [ out; h.claim ] | [] -> [ out; h.last; h.claim ] | e -> e in
      let silent = (e.at -. h.last.t) /. 60. in
      let episode = refused { h with episode = begun } e ~asker_card ~module_ ~from_:(module_of s asker_card) ~silent in
      { s with quiet = SMap.add e.on { h with episode } s.quiet }
  | Some _ | None -> s

let refusal_of = function
  | Refused x -> Some x
  | Claimed | Verified | Committed _ | Last_sign _ | Lease_ran_out | Released _ | Granted _ -> None

let work_ended s (e : ev) r =
  match (SMap.find_opt e.on s.work, r) with
  | Some d, Closed when d.committed ->
      let steps = d.first :: List.rev (step s e (Released r) :: d.since) in
      found s { kind = Work; card = e.on; holder = Option.value d.first.agent ~default:""; steps }
  | Some _, (Closed | Handed_back | Parked) | None, (Closed | Handed_back | Parked) -> s

(* The end of a holding: its work instance and its quiet holder instance end with it, and what the askers were refused
   is owed to them. *)
let released s (e : ev) r =
  let s = work_ended s e r in
  let s = match SMap.find_opt e.on s.quiet with
    | Some ({ episode = _ :: _; _ } as h) ->
        let steps = List.rev (step s e (Released r) :: h.episode) in
        let owed = List.filter_map (fun st -> Option.map (fun x -> (x.asker, x.module_)) (refusal_of st.act)) steps in
        let instance = { kind = Quiet_holder; card = e.on; holder = h.holder; steps } in
        { s with ended = s.ended @ [ { instance; owed = List.sort_uniq compare owed } ] }
    | Some { episode = []; _ } | None -> s
  in
  { s with work = SMap.remove e.on s.work; quiet = SMap.remove e.on s.quiet; held = SMap.remove e.on s.held }

let on_event ~term s (e : ev) =
  match e.said with
  | Claim -> claim s e
  | Verifying -> worked s e Verified ~committed:false
  | Committing c -> worked s e (Committed c) ~committed:true
  | Extended m -> extended s e m
  | Asked a -> asked ~term s e ~wanted:a.wanted ~asker_card:a.asker_card
  | Release r -> released (heard s e) e r
  | Sign -> heard s e

let find ~term_minutes ~cards events =
  let cards = List.fold_left (fun m (c : card) -> SMap.add c.id c m) SMap.empty cards in
  let empty = { cards; held = SMap.empty; work = SMap.empty; quiet = SMap.empty; ended = []; found = [] } in
  let s = List.fold_left (on_event ~term:(float_of_int term_minutes)) empty (List.filter_map ev_of events) in
  let all = s.found @ List.map (fun x -> x.instance) s.ended in
  let first (i : instance) = match i.steps with st :: _ -> st.t | [] -> 0. in
  List.stable_sort (fun a b -> compare (first a) (first b)) all
