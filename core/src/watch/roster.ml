type state = Working | Blocked | Stopped | Finished

type known = { name : string; aliases : string list; role : string; at : string; started : float }

type agent = {
  name : string; known : known option; state : state; hands : Standing.hand list; last : string option;
  reason : string option; quiet : float option;
}

type t = { agents : agent list; hands : Standing.hand list; closed : Standing.closed list }

let sprintf = Printf.sprintf
let once names = List.fold_left (fun kept n -> if List.mem n kept then kept else kept @ [ n ]) [] names
let goes_by name (k : known) = k.name = name || List.mem name k.aliases

let announced events =
  let announce known (e : Git.event) =
    match e.agent with
    | Some name when Git.kind_name e.kind = "roster" && name <> "" ->
        let was = match Jx.str_opt e.json "was" with Some "" | None -> None | was -> was in
        let before = List.filter_map (fun n -> List.find_opt (goes_by n) known) (Option.to_list was @ [ name ]) in
        let names = once (List.concat_map (fun (k : known) -> k.aliases @ [ k.name ]) before @ Option.to_list was) in
        let say key called kept = match (Jx.str ~default:"" e.json key, before) with "", k :: _ -> kept k | "", [] -> sprintf "no %s given" called | said, _ -> said in
        let one = { name; aliases = List.filter (( <> ) name) names; role = say "role" "role" (fun k -> k.role); at = say "at" "place" (fun k -> k.at);
            started = (if was = None || before = [] then e.t else List.fold_left (fun t k -> Float.min t k.started) infinity before) } in
        one :: List.filter (fun k -> not (List.memq k before)) known
    | _ -> known
  in
  List.sort (fun (a : known) (b : known) -> compare a.name b.name) (List.fold_left announce [] events)

let now_called known name = match List.find_opt (goes_by name) known with Some k -> k.name | None -> name

(* Each agent that holds nothing now and closed a card within flow.card_minutes: the last it closed. *)
let just_closed (m : Moment.t) known (hands : Standing.hand list) =
  let busy = List.map (fun (h : Standing.hand) -> now_called known h.holder) hands in
  let closing last (e : Git.event) =
    match e.agent with Some a when e.kind = Git.Done && a <> "" -> let a = now_called known a in (a, e) :: List.remove_assoc a last | _ -> last in
  let late (e : Git.event) = (m.now -. e.t) /. 60. > float_of_int (Standing.limit m) in
  List.fold_left closing [] m.events
  |> List.filter (fun (a, e) -> not (List.mem a busy || late e))
  |> List.sort (fun (a, _) (b, _) -> compare a b)
  |> List.map (fun (by, e) -> Standing.closed m ~by e)

(* Stopped: no sign at all, or none within flow.quiet_minutes, when the leases of its cards end too. *)
let silent (m : Moment.t) = function None -> true | Some quiet -> quiet > float_of_int (Watch_stopped.term m.project)

let least = List.fold_left (fun best q -> match best with Some b when b <= q -> best | _ -> Some q) None

let with_cards m name known (hands : Standing.hand list) =
  let heard = List.filter (fun (h : Standing.hand) -> not (silent m h.quiet)) hands in
  let waits = List.for_all (fun (h : Standing.hand) -> h.state = Blocked) heard in
  { name; known; hands; last = None; quiet = least (List.filter_map (fun (h : Standing.hand) -> h.quiet) hands);
    state = (match heard with [] -> Stopped | _ -> if waits then Blocked else Working);
    reason = (match heard with h :: _ when waits -> h.reason | _ -> None) }

let without_cards (m : Moment.t) name known names =
  let its agent = List.mem agent names in
  let mine = List.filter (fun (e : Git.event) -> Option.fold ~none:false ~some:its e.agent) m.events in
  let last = List.fold_left (fun last (e : Git.event) -> match e.kind with Git.Claim | Done -> Some e | _ -> last) None mine in
  let signs = List.map (fun (e : Git.event) -> e.t) mine @ List.filter_map (fun (f : Flash_types.flash) -> if its f.agent then Some f.t else None) m.flashes in
  let quiet = least (List.map (fun t -> (m.now -. t) /. 60.) signs) |> Option.map Standing.tenth in
  let builder = match known with Some (k : known) -> k.role = "builder" || k.role = "" | None -> true in
  let agent = { name; known; hands = []; last = None; reason = None; quiet; state = (if silent m quiet then Stopped else Working) } in
  match last with Some { kind = Done; card; _ } when builder -> { agent with state = Finished; last = card } | _ -> agent

let read (m : Moment.t) needs =
  let known = announced m.events and hands = Standing.in_hand m needs in
  let closed = just_closed m known hands in
  let named = List.map (fun (k : known) -> k.name) known and busy = List.map (fun (h : Standing.hand) -> now_called known h.holder) hands in
  let one name =
    let k = List.find_opt (fun (k : known) -> k.name = name) known in
    let names = name :: Option.fold ~none:[] ~some:(fun (k : known) -> k.aliases) k in
    match List.filter (fun (h : Standing.hand) -> List.mem h.holder names) hands with
    | [] -> without_cards m name k names
    | held -> with_cards m name k held
  in
  { agents = List.map one (List.sort_uniq compare (named @ busy @ List.map (fun (c : Standing.closed) -> c.by) closed)); hands; closed }

(* A number of minutes as the lines say it. *)
let figure = function Some x -> sprintf "%.1f" x | None -> "None"

let label (a : agent) =
  match a.known with
  | Some k when k.role <> "" ->
      sprintf "%s (%s%s, %s)" a.name (if k.aliases = [] then "" else "was " ^ String.concat ", " k.aliases ^ "; ") k.role k.at
  | _ -> a.name

let went card in_hand (s : Standing.spent) =
  sprintf "  %s: in hand %s = staffed %s + machine %.1f + worked %.1f minutes" card (figure in_hand) (figure s.staffed) s.machine s.worked

(* The step a holder flashed, and the last it said once it stopped: the step it was at is over then, so it is quoted, as
   the watch does. *)
let step_of (h : Standing.hand) =
  match h.flash with
  | Some f -> sprintf ", step %d of %d: %s" f.step f.of_ (if f.note <> "" then f.note else Option.value f.doing ~default:"")
  | None -> ", no flash yet"

let last_said (h : Standing.hand) = match h.words with Some w -> ". The last it said: " ^ w | None -> ". It left no word why"

(* One agent and one card of its own. A silence still inside the lease is said with its minutes. *)
let hand_line (a : agent) (h : Standing.hand) =
  let what, step, said =
    match a.state with
    | Stopped -> ("has stopped on", "", last_said h)
    | Blocked -> ("is blocked on", step_of h, "")
    | Working | Finished -> ("is working on", step_of h, "") in
  let tail = if h.state = Blocked then ". Blocked: " ^ Option.value h.reason ~default:"" else "" in
  let quiet = if h.state = Silent || a.state = Stopped then sprintf ". No sign for %s minutes" (figure h.quiet) else "" in
  sprintf "%s %s %s (module %s), %s minutes in hand%s%s%s%s" (label a) what h.card.id h.card.module_ (figure h.in_hand) step tail quiet said

let lines t =
  let closed (a : agent) = List.find_opt (fun (c : Standing.closed) -> c.by = a.name && Some c.closed = a.last) t.closed in
  let say (a : agent) =
    match (a.state, closed a) with
    | Finished, Some c -> [ (sprintf "%s just finished %s, %.1f minutes ago" (label a) c.closed c.ago, Some (went c.closed c.took c.spent)) ]
    | Finished, None -> []
    | _ when a.hands <> [] -> List.map (fun (h : Standing.hand) -> (hand_line a h, Some (went h.card.id h.in_hand h.spent))) a.hands
    | Stopped, _ -> [ (sprintf "%s has stopped: no sign for %s minutes, and no card in hand" (label a) (figure a.quiet), None) ]
    | _ -> [ (sprintf "%s is working, with no card in hand. Last sign %s minutes ago" (label a) (figure a.quiet), None) ]
  in
  let before = List.filter (fun (a : agent) -> a.state = Finished && closed a = None) t.agents in
  List.concat_map say t.agents @ if before = [] then [] else [ ("finished earlier: " ^ String.concat ", " (List.map label before), None) ]

let opt f = function Some x -> f x | None -> `Null
let text s = `String s
let number x = `Float x
let texts l = `List (List.map text l)

let spent (s : Standing.spent) = [ ("staffed", opt number s.staffed); ("machine", number s.machine); ("worked", number s.worked) ]

let hand_json (h : Standing.hand) =
  let flash f = opt f h.flash and said f = match h.flash with Some fl -> opt text (f fl) | None -> `Null in
  let state = match h.state with Working -> "working" | Blocked -> "blocked" | Silent -> "silent" in
  `Assoc ([ ("agent", text h.holder); ("card", text h.card.id); ("module", text h.card.module_); ("surface", texts h.card.surface); ("state", text state);
      ("reason", opt text h.reason); ("claimed", opt number h.claimed); ("minutes_in_hand", opt number h.in_hand);
      ("step", flash (fun f -> `Int f.step)); ("of", flash (fun f -> `Int f.of_)); ("note", said (fun f -> Some f.note)); ("doing", said (fun f -> f.doing));
      ("last_words", opt text h.words); ("last_sign_minutes_ago", opt number h.quiet) ] @ spent h.spent)

let closed_json (c : Standing.closed) =
  `Assoc ([ ("agent", text c.by); ("card", text c.closed); ("state", text "finished"); ("minutes_ago", number c.ago); ("minutes_in_hand", opt number c.took) ] @ spent c.spent)

let agent_json (a : agent) =
  let state = match a.state with Working -> "working" | Blocked -> "blocked" | Stopped -> "stopped" | Finished -> "finished" in
  let known f = opt f a.known in
  `Assoc [ ("agent", text a.name); ("aliases", texts (Option.fold ~none:[] ~some:(fun (k : known) -> k.aliases) a.known)); ("role", known (fun k -> text k.role));
      ("at", known (fun k -> text k.at)); ("started", known (fun k -> number k.started)); ("state", text state);
      ("cards", texts (List.map (fun (h : Standing.hand) -> h.card.id) a.hands @ Option.to_list a.last));
      ("reason", opt text a.reason); ("last_sign_minutes_ago", opt number a.quiet) ]

let to_json m t =
  [ ("agents", `List (List.map hand_json t.hands @ List.map closed_json t.closed)); ("roster", `List (List.map agent_json t.agents));
    ("lines", `List (List.map (fun (line, went) -> `List [ text line; opt text went ]) (lines t))); ("no_sign", texts (Standing.no_sign m t.hands)) ]
