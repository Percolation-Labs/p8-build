type want = Claim | Extend of { module_ : string; why : string } | Lease of Lease.thing list | Release of { files : string list; why : string }

type ask = { card : string; agent : string; want : want; worked : (string * float) list; tool : string option }

let sprintf = Printf.sprintf
let listed = Option.value ~default:[]

let things (a : ask) (c : Card_types.card) : Lease.thing list =
  match a.want with
  | Claim -> List.map (fun m -> Lease.Contract m) (listed c.contract)
  | Lease ts -> ts
  | Extend _ | Release _ -> []

let thing_words = function Lease.File p -> "the file " ^ p | Lease.Contract m -> "the contract of the module " ^ m

let minutes n = if n = 1 then "1 minute" else sprintf "%d minutes" n

let ago seen ~now (h : Lease.hold) =
  match Lease.last_heard seen ~holder:h.holder ~card:h.card with
  | Some t -> sprintf "last heard from %s ago" (minutes (truncate ((now -. t) /. 60.)))
  | None -> "not yet heard from on that card"

let runs ~now = function
  | Some m ->
      let at = Unix.gmtime (now +. (m *. 60.)) in
      sprintf "Its lease runs out in %s, at %02d:%02d UTC: ask again then, not before." (minutes (truncate (Float.ceil m))) at.tm_hour at.tm_min
  | None -> "Its lease has not started to run, because its holder has not been heard from on that card yet."

let stepped seen ~now (h : Lease.hold) =
  match Lease.declared seen ~holder:h.holder ~card:h.card with
  | Some s when s.declared +. (s.minutes *. 60.) > now ->
      let at = Unix.gmtime s.declared in
      sprintf " It declared a step of %s at %02d:%02d UTC, and a declared step holds the lease." (minutes (truncate s.minutes)) at.tm_hour at.tm_min
  | Some _ | None -> ""

let rule = function
  | Lease.File _ -> "A file has one holder at a time."
  | Lease.Contract _ -> "A contract has one holder: send the change to its holder as a need."

let refusal seen ~now ((h : Lease.hold), left) =
  sprintf "occupied: %s is held by %s on card %s, %s.%s %s %s" (thing_words h.thing) h.holder h.card (ago seen ~now h)
    (stepped seen ~now h) (rule h.thing) (runs ~now left)

let waited_for ((h : Lease.hold), _) = match h.thing with Lease.File p -> p | Lease.Contract _ -> h.card

let wait_offer (a : ask) held =
  match List.sort_uniq compare (List.map waited_for held) with
  | [] -> None
  | things -> Some (sprintf "Or wait, woken as soon as it frees, in the order asked: p8 open %s %s --agent %s --wait" a.card (String.concat " " things) a.agent)

let back (a : ask) (seen : Lease.seen) ~now ~term (h : Lease.hold) outcome : Card_types.handback =
  let quiet = Option.map (fun t -> (now -. t) /. 60.) (Lease.last_heard seen ~holder:h.holder ~card:h.card) in
  let flash = List.find_opt (fun (f : Flash_types.flash) -> f.agent = h.holder && f.card = h.card) seen.flashes in
  let silent = sprintf "%s was silent on it for %s, past the %d of flow.quiet_minutes" h.holder (minutes (truncate (Option.value quiet ~default:0.))) term in
  let wanted = sprintf "%s wanted %s" a.agent (thing_words h.thing) in
  let why =
    match outcome with
    | Lease.Handed_back -> sprintf "its lease ran out: %s, and %s" silent wanted
    | Lease.Closed -> sprintf "its work is in, committed under its Card line and verified, and its lease ran out: %s, and %s" silent wanted
    | Lease.Carried -> sprintf "it was handed back from %s keeping what was put, and %s, which carries it" h.holder wanted
  in
  let from f = Option.map f flash in
  { held_by = h.holder; by = a.agent; why; silent_minutes = quiet; step = from (fun f -> f.step); of_ = from (fun f -> f.of_);
    note = from (fun f -> f.note) }

let less files ~taken = match List.filter (fun p -> not (List.mem p taken)) (listed files) with [] -> None | kept -> Some kept

let ended (a : ask) (h : Lease.hold) ~taken (c : Card_types.card) (b : Card_types.handback) outcome =
  let kept = less c.files ~taken in
  match outcome with
  | Lease.Handed_back ->
      let event = Event_types.Handed_back { agent = a.agent; card = h.card; held_by = b.held_by; by = b.by; why = b.why;
                                            silent_minutes = b.silent_minutes; step = b.step; of_ = b.of_; note = b.note } in
      let keeps = match kept with Some fs -> ", keeping " ^ String.concat ", " fs | None -> "" in
      ( { c with owner = None; status = Open; handed_back = Some b; resumed = None; files = kept }, event,
        sprintf "%s handed %s back, held by %s" a.agent h.card h.holder, sprintf "took over an expired lease%s: %s" keeps b.why )
  | Lease.Closed ->
      ( { c with status = Done; closed_by = Some b; files = None },
        Event_types.Done { agent = a.agent; card = h.card; held_by = Some b.held_by; by = Some b.by; why = Some b.why;
                           silent_minutes = b.silent_minutes; step = b.step; of_ = b.of_; note = b.note },
        sprintf "%s closed %s for %s, whose work is in" a.agent h.card h.holder, sprintf "closed %s for %s: %s" h.card h.holder b.why )
  | Lease.Carried ->
      ( { c with files = kept },
        Event_types.Release { agent = a.agent; card = h.card; files = taken; why = b.why },
        sprintf "%s carries %s from %s" a.agent (String.concat ", " taken) h.card, sprintf "carried from %s: %s" h.card b.why )

let files_of ts = List.filter_map (function Lease.File p -> Some p | Lease.Contract _ -> None) ts
let contracts_of ts = List.filter_map (function Lease.Contract m -> Some m | Lease.File _ -> None) ts
let union old more = Some (List.sort_uniq compare (listed old @ more))
let nonempty = function [] -> None | xs -> Some xs

let granted (a : ask) (c : Card_types.card) ~now : Card_types.card =
  match a.want with
  | Claim ->
      let c = match c.waits_on with None -> c | Some _ -> { c with resumed = Some now; waits_on = None } in
      { c with status = Doing; owner = Some a.agent }
  | Extend { module_ = m; _ } when List.mem m c.surface -> c
  | Extend { module_ = m; _ } -> { c with surface = c.surface @ [ m ]; extended = Some (listed c.extended @ [ m ]) }
  | Lease ts -> { c with files = union c.files (files_of ts); contract = union c.contract (contracts_of ts) }
  | Release { files; _ } -> { c with files = nonempty (List.filter (fun p -> not (List.mem p files)) (listed c.files)) }

let lease_path ~project = function
  | Lease.File p -> Printf.sprintf "%s/leases/files/%s.json" project p
  | Lease.Contract m -> Printf.sprintf "%s/leases/contracts/%s.json" project m

let leases (a : ask) (c : Card_types.card) ~project : Board.lease list =
  let names = Jx.to_line (`Assoc [ ("card", `String a.card); ("holder", `String a.agent) ]) ^ "\n" in
  let take t = Board.Taken { path = lease_path ~project t; contents = names } in
  match a.want with
  | Claim | Lease _ -> List.map take (things a c)
  | Release { files; _ } -> List.map (fun p -> Board.Freed (lease_path ~project (Lease.File p))) files
  | Extend _ -> []

let kept (a : ask) (c : Card_types.card) =
  let has xs x = List.mem x (listed xs) in
  match a.want with
  | Lease ts -> List.for_all (function Lease.File p -> has c.files p | Lease.Contract m -> has c.contract m) ts
  | Claim | Extend _ | Release _ -> true

let grant_event (a : ask) =
  match a.want with
  | Claim -> (Event_types.Claim { agent = a.agent; card = a.card }, sprintf "%s claimed %s" a.agent a.card)
  | Extend { module_ = m; why } ->
      ( Event_types.Extend { agent = a.agent; card = a.card; module_ = m; why; granted = true; other = None; holder = None; left = None },
        sprintf "%s extended %s into the module %s" a.agent a.card m )
  | Lease ts ->
      ( Event_types.Lease { agent = a.agent; card = a.card; files = files_of ts; contracts = nonempty (contracts_of ts) },
        sprintf "%s leased %s on %s" a.agent (String.concat ", " (List.map thing_words ts)) a.card )
  | Release { files; why } ->
      (Event_types.Release { agent = a.agent; card = a.card; files; why }, sprintf "%s released %s on %s" a.agent (String.concat ", " files) a.card)

let refused_event (a : ask) ((h : Lease.hold), left) =
  let path, module_ = match h.thing with Lease.File p -> (Some p, None) | Lease.Contract m -> (None, Some m) in
  ( Event_types.Occupied { agent = a.agent; card = h.card; holder = h.holder; module_; path; wanted = Some a.card; left },
    sprintf "%s found %s held by %s on %s" a.agent (thing_words h.thing) h.holder h.card )
