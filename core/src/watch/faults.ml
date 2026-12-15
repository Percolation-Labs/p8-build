let sprintf = Printf.sprintf
let fresh = function None -> true | Some (e : Git.event) -> List.mem e.kind Git.[ Put; Commit; Taken_back; Follow; In_place ]
let minutes (m : Moment.t) t = (m.now -. t) /. 60.
let limit (m : Moment.t) = Settings.number m.project.config "flow.card_minutes"

(* ---- where a file falls ---- *)

let module_of (m : Moment.t) nested path =
  if List.exists (Folder.within path) nested then None else List.nth_opt (Ownership.owners m.project.schematic path) 0

(* The card that leases a file, or else the first card in hand whose modules take it in. *)
let owner (m : Moment.t) nested path =
  let hands = List.filter (fun (c : Card_types.card) -> c.status = Doing) m.cards in
  let leases (c : Card_types.card) = List.mem path (Option.value c.files ~default:[]) in
  let works (c : Card_types.card) = match module_of m nested path with Some id -> List.mem id c.surface | None -> false in
  match List.find_opt leases hands with Some c -> Some (c, true) | None -> Option.map (fun c -> (c, false)) (List.find_opt works hands)

let holder (c : Card_types.card) = Option.value c.owner ~default:"nobody"

(* ---- the lines ---- *)

(* Files under one key, the keys in order and the files of each as they came. *)
let grouped key all =
  let keys = List.sort_uniq compare (List.map key all) in
  List.map (fun k -> (k, List.filter (fun one -> key one = k) all)) keys

let in_place (m : Moment.t) (folder : Folder.t) =
  let found (path, now) =
    let name = Option.value (module_of m folder.nested path) ~default:"none" in
    match owner m folder.nested path with
    | Some (c, _) when Folder.put_by m.project ~card:c.id (path, now) -> None
    | Some (c, _) -> Some ((name, sprintf "Its holder %s opens them as they stand: p8 open %s <path>." (holder c) c.id), path)
    | None -> Some ((name, "Nobody holds it."), path)
  in
  let line ((name, who), files) =
    let count = List.length files in
    sprintf "fault line: %d files of the module %s were edited in place in the shared folder and never put: %s%s. %s" count name
      (String.concat ", " (List.filteri (fun i _ -> i < 3) (List.map snd files)))
      (if count > 3 then sprintf " and %d more" (count - 3) else "") who
  in
  List.map line (grouped fst (List.filter_map found folder.edited))

(* When the agent that has the card took it: a claim by the agent that had it already starts nothing again. *)
let claimed (m : Moment.t) card =
  let claim (by, at) (e : Git.event) = if e.kind = Git.Claim && e.card = Some card && by <> Some e.agent then (Some e.agent, e.t) else (by, at) in
  snd (List.fold_left claim (None, 0.) m.events)

let late (m : Moment.t) (c : Card_types.card) =
  let since = Float.max (claimed m c.id) (Option.value c.resumed ~default:0.) in
  if c.status <> Doing || since = 0. || minutes m since <= float_of_int (limit m) then None
  else
    Some (sprintf "fault line: the card %s has been in the hands of %s for %d minutes, past the %d of flow.card_minutes. Cut it smaller, or record what blocks it with p8 need."
        c.id (holder c) (int_of_float (minutes m since)) (limit m))

let idle (m : Moment.t) =
  let drawn = List.map (fun c -> Jx.str c "id") (Jx.list m.project.schematic.raw "cards") in
  List.map (sprintf "fault line: the card %s is open and in nobody's hands. Claim it, or park it on the roadmap with p8 park.")
    (Watch_idle.overdue ~now:m.now ~limit:(limit m) (Watch_idle.free ~drawn m.events m.cards))

let over (m : Moment.t) (c : Card_types.card) =
  let waits_on = Option.value c.waits_on ~default:[] in
  let is_done id = List.exists (fun (o : Card_types.card) -> o.id = id && o.status = Done) m.cards in
  if c.status <> Waiting || not (List.for_all is_done waits_on) then None
  else
    Some (sprintf "fault line: the card %s waited on %s and all of them are done. Take it up again: p8 claim %s --agent %s" c.id
        (String.concat ", " waits_on) c.id (Option.value c.owner ~default:"<agent>"))

let place m nested path =
  match (owner m nested path, List.find_opt (Folder.within path) nested, module_of m nested path) with
  | Some (c, true), _, _ -> sprintf "leased by %s on card %s" (holder c) c.id
  | Some (c, false), _, Some id -> sprintf "in the module %s, where card %s (%s) works" id c.id (holder c)
  | _, Some folder, _ -> sprintf "inside the nested project %s, whose own board holds it" folder
  | _, None, Some id -> sprintf "in the module %s, which nobody holds" id
  | _, None, None -> "in no module"

let unclaimed (m : Moment.t) nested needs =
  let waiting = List.filter (fun (n : Needs.t) -> Needs.unclaimed n && minutes m n.t > float_of_int (limit m)) needs in
  let line (path, (needs : Needs.t list)) =
    let oldest = List.fold_left (fun t (n : Needs.t) -> Float.min t n.t) infinity needs in
    sprintf "fault line: %s on %s, %s, unclaimed for %d minutes, past the %d of flow.card_minutes. Asked by %s.%s"
      (match List.length needs with 1 -> "1 need" | n -> sprintf "%d needs" n)
      (if path = "" then "no named file" else path)
      (place m nested path) (int_of_float (minutes m oldest)) (limit m)
      (String.concat ", " (List.sort_uniq compare (List.map (fun (n : Needs.t) -> n.agent) needs)))
      (if path = "" then "" else sprintf " Take it: p8 needs --take %s --agent <you>" path)
  in
  List.map line (grouped (fun (n : Needs.t) -> Option.value n.path ~default:"") waiting)

(* It is the fault of no one commit, so it stays on the board until a card makes the tests faster. *)
let slow (m : Moment.t) =
  let budget = Settings.number m.project.config "testing.local_budget_secs" in
  let newest = List.fold_left (fun last (e : Git.event) -> if e.kind = Git.Verified then Jx.float_opt e.json "secs" else last) None m.events in
  match newest with
  | Some secs when secs > float_of_int budget ->
      [ sprintf "fault line: verifying the trunk takes %.0fs of processor time, past the %d of testing.local_budget_secs. Cut a card to make the tests faster." secs budget ]
  | _ -> []

let lines (m : Moment.t) (folder : Folder.t) needs =
  let by_id (a : Card_types.card) (b : Card_types.card) = compare a.id b.id in
  let m = { m with cards = List.sort by_id m.cards } in
  in_place m folder @ List.filter_map (late m) m.cards @ idle m @ List.filter_map (over m) m.cards @ unclaimed m folder.nested needs @ slow m
