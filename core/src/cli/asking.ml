type ask = { card : string; agent : string; module_ : string option; why : string; worked : (string * float) list; state_by : string list }

let ( let* ) = Result.bind
let sprintf = Printf.sprintf

let usage =
  [ ("claim", "claim <card> --agent A: take a card and every module of its surface, once the lease decides");
    ("extend", "extend <card> <module> --agent A --why W: grow a card you hold by one module, once the lease decides") ]

let split args =
  let named = [ "--agent"; "--why"; "--worked"; "--project"; "--state-by" ] in
  let rec go opts pos = function
    | [] -> Ok (opts, List.rev pos)
    | k :: v :: rest when List.mem k named -> go ((String.sub k 2 (String.length k - 2), v) :: opts) pos rest
    | a :: _ when String.length a > 1 && a.[0] = '-' -> Error ("unknown or incomplete option " ^ a)
    | a :: rest -> go opts (a :: pos) rest
  in
  go [] [] args

let worked text =
  let pair s = match String.split_on_char '=' s with [ c; t ] -> Option.map (fun t -> (c, t)) (float_of_string_opt t) | _ -> None in
  let items = List.filter (( <> ) "") (String.split_on_char ',' text) in
  let got = List.filter_map pair items in
  if List.length got = List.length items then Ok got else Error "--worked takes <card>=<seconds>,<card>=<seconds>..."

let parse args =
  let* opts, pos = split args in
  let get k = Option.value (List.assoc_opt k opts) ~default:"" in
  let* worked = worked (get "worked") in
  let state_by = List.rev (List.filter_map (fun (k, v) -> if k = "state-by" then Some v else None) opts) in
  let ask card module_ = { card; agent = get "agent"; module_; why = get "why"; worked; state_by } in
  let* a =
    match pos with
    | [ "claim"; card ] -> Ok (ask card None)
    | [ "extend"; card; m ] -> Ok (ask card (Some m))
    | _ -> Error "say what is asked: p8b claim <card> --agent A, or p8b extend <card> <module> --agent A --why W"
  in
  if a.agent = "" then Error "say who asks: --agent <name>"
  else if a.module_ <> None && a.why = "" then Error "say why the card needs the module: --why \"...\""
  else Ok ((if get "project" = "" then "." else get "project"), a)

let term config = match Jx.int_opt (Jx.field config "flow") "lease_minutes" with Some n when n > 0 -> n | _ -> 25

let step_cap config ~term = match Jx.int_opt (Jx.field config "flow") "step_cap_minutes" with Some n when n > 0 -> n | _ -> 4 * term

let minutes n = if n = 1 then "1 minute" else sprintf "%d minutes" n

let refusal seen ~now ((h : Lease.hold), left) =
  let ago =
    match Lease.last_heard seen ~holder:h.holder ~card:h.card with
    | Some t -> sprintf "last heard from %s ago" (minutes (truncate ((now -. t) /. 60.)))
    | None -> "not yet heard from on that card"
  in
  let runs =
    match left with
    | Some m ->
        let at = Unix.gmtime (now +. (m *. 60.)) in
        sprintf "Its lease runs out in %s, at %02d:%02d UTC: ask again then, not before." (minutes (truncate (Float.ceil m))) at.tm_hour at.tm_min
    | None -> "Its lease has not started to run, because its holder has not been heard from on that card yet."
  in
  let stepped =
    match Lease.declared seen ~holder:h.holder ~card:h.card with
    | Some s when s.declared +. (s.minutes *. 60.) > now ->
        let at = Unix.gmtime s.declared in
        sprintf " It declared a step of %s at %02d:%02d UTC, and a declared step holds the lease." (minutes (truncate s.minutes)) at.tm_hour at.tm_min
    | Some _ | None -> ""
  in
  sprintf "occupied: the module %s is held by %s on card %s, %s.%s A module has one holder at a time. %s" h.module_ h.holder h.card ago stepped runs

(* The board as one ask sees it. The trunk's Card lines are read under the project's own folder, as p8 done reads them. *)
let carried (p : Project.t) =
  let args = [ "log"; "--format=%(trailers:key=Card,valueonly)"; "--"; "." ] in
  let r = Git.git p.root args in
  if r.code <> 0 then Error (sprintf "git %s in %s failed: %s" (String.concat " " args) p.root (String.trim r.err))
  else Ok (List.sort_uniq compare (List.filter (( <> ) "") (List.map String.trim (String.split_on_char '\n' r.out))))

(* Board and Git are given the top of the repository, because the board is one branch of the whole repository. A board,
   a signal branch or a trunk Git cannot read is an error, so it is never taken for one on which nobody holds anything
   or every holder is silent. *)
let read_board (p : Project.t) worked =
  let project = p.schematic.name in
  let* events = Git.read_events p.repo ~project in
  let* cards = Git.read_board_cards p.repo ~project in
  let* flashes = Board.latest_flashes p.repo ~project in
  let* carried = carried p in
  Ok ({ Lease.events; flashes; worked; carried }, Lease.holds cards)

let message (a : ask) body say = { Board.author = a.agent; body; say }
(* The state file every board commit carries, written by the tool that asked, its one writer: [<tool> state-file].
   The tool is the command it named, word for word, such as its interpreter and its p8.py. *)
let state_file (tool : string) (words : string list) ~parent ~files ~event =
  let changed = List.map (fun (path, blob) -> path ^ "=" ^ blob) files in
  let args = ("state-file" :: Option.fold ~none:[] ~some:(fun c -> [ "--parent"; c ]) parent) @ ("--changed" :: changed) in
  let r = Proc.run ~stdin:event tool (words @ args) in
  let named = String.concat " " (tool :: words) in
  if r.code = 0 then Ok r.out else Error (sprintf "%s state-file could not write the board's state.json: %s" named (String.trim r.err))

let follow (p : Project.t) (a : ask) =
  match a.state_by with
  | [] -> []
  | tool :: words -> [ { Board.path = p.schematic.name ^ "/state.json"; write = state_file tool words } ]

let warn = function Ok _ -> () | Error e -> prerr_endline ("p8b: " ^ e)

let sync (p : Project.t) =
  match Board.sync p.repo with
  | Ok dropped -> List.iter (fun s -> print_endline ("dropped on sync, origin had changed what it wrote first: " ^ s)) dropped
  | Error e -> prerr_endline ("p8b: origin could not be reached, so this works on the local board: " ^ e)

(* What a card whose lease ran out carries about it: the global type Handback, as a hand-back writes it (parking.py). *)
let back (a : ask) (seen : Lease.seen) ~now ~term (h : Lease.hold) outcome : Card_types.handback =
  let quiet = Option.map (fun t -> (now -. t) /. 60.) (Lease.last_heard seen ~holder:h.holder ~card:h.card) in
  let flash = List.find_opt (fun (f : Flash_types.flash) -> f.agent = h.holder && f.card = h.card) seen.flashes in
  let whole = truncate (Option.value quiet ~default:0.) in
  let silent = sprintf "%s was silent on it for %s, past the %d of flow.lease_minutes" h.holder (minutes whole) term in
  let wanted = sprintf "%s wanted the module %s" a.agent h.module_ in
  let why =
    match outcome with
    | Lease.Handed_back -> sprintf "its lease ran out: %s, and %s" silent wanted
    | Lease.Closed -> sprintf "its work is in, committed under its Card line and verified, and its lease ran out: %s, and %s" silent wanted
  in
  let from f = Option.map f flash in
  { held_by = h.holder; by = a.agent; why; silent_minutes = quiet;
    step = from (fun f -> f.step); of_ = from (fun f -> f.of_); note = from (fun f -> f.note) }

(* The card and the event that end a holding whose lease ran out: handed back open, or closed when its work is in. *)
let ended (a : ask) (h : Lease.hold) (c : Card_types.card) (b : Card_types.handback) outcome =
  match outcome with
  | Lease.Handed_back ->
      let event = Event_types.Handed_back { agent = a.agent; card = h.card; held_by = b.held_by; by = b.by; why = b.why;
                                            silent_minutes = b.silent_minutes; step = b.step; of_ = b.of_; note = b.note } in
      ( { c with owner = None; status = Open; handed_back = Some b; resumed = None },
        message a event (sprintf "%s handed %s back, held by %s" a.agent h.card h.holder), "took over an expired lease: " ^ b.why )
  | Lease.Closed ->
      ( { c with status = Done; closed_by = Some b },
        message a
          (Event_types.Done { agent = a.agent; card = h.card; held_by = Some b.held_by; by = Some b.by; why = Some b.why;
                              silent_minutes = b.silent_minutes; step = b.step; of_ = b.of_; note = b.note })
          (sprintf "%s closed %s for %s, whose work is in" a.agent h.card h.holder),
        sprintf "closed %s for %s: %s" h.card h.holder b.why )

(* One card whose lease ran out, written once. False when the card changed since it was read, so the ask starts again. *)
let hand_over (p : Project.t) a seen ~now ~term ((h : Lease.hold), outcome) =
  let project = p.schematic.name in
  match Board.read_card p.repo ~project h.card with
  | Error e -> Error e
  | Ok (Some (blob, c)) when c.status = Doing ->
      let card, m, line = ended a h c (back a seen ~now ~term h outcome) outcome in
      let* wrote = Board.write_card ~follow:(follow p a) p.repo ~project ~blob:(Some blob) card m in
      if wrote then print_endline line;
      Ok wrote
  | Ok (Some _ | None) -> Ok true

(* Each card once: every hold of one card has the same outcome. *)
let hand_all p a seen ~now ~term taken =
  let once acc ((h : Lease.hold), o) = if List.exists (fun ((g : Lease.hold), _) -> g.card = h.card) acc then acc else acc @ [ (h, o) ] in
  List.fold_left (fun acc x -> match acc with Ok true -> hand_over p a seen ~now ~term x | stop -> stop) (Ok true) (List.fold_left once [] taken)

let occupied (p : Project.t) a holder =
  let event = Event_types.Occupied { agent = a.agent; card = a.card; holder; module_ = None; wanted = None; left = None } in
  warn (Board.record ~follow:(follow p a) p.repo ~project:p.schematic.name (message a event (sprintf "%s found %s already on %s" a.agent holder a.card)));
  print_endline (sprintf "occupied by %s. Delegate to them or take other work." holder);
  3

(* The event a refused ask leaves on the board, naming the first module it was refused and the minutes its lease had
   left, none when it has not started to run. *)
let refused (a : ask) ((h : Lease.hold), left) =
  match a.module_ with
  | None ->
      message a (Event_types.Occupied { agent = a.agent; card = h.card; holder = h.holder; module_ = Some h.module_; wanted = Some a.card; left })
        (sprintf "%s found %s already on %s" a.agent h.holder h.card)
  | Some m ->
      message a
        (Event_types.Extend { agent = a.agent; card = a.card; module_ = m; why = a.why; granted = false; other = Some h.card; holder = Some h.holder; left })
        (sprintf "%s asked to extend %s into the module %s, granted: False" a.agent a.card m)

let refuse (p : Project.t) a seen ~now held =
  (match held with first :: _ -> warn (Board.record ~follow:(follow p a) p.repo ~project:p.schematic.name (refused a first)) | [] -> ());
  sync p;
  List.iter (fun x -> print_endline (refusal seen ~now x)) held;
  print_endline (sprintf "nothing was taken. Ask for what you need in it: p8 need <path> --agent %s --why \"...\"" a.agent);
  3

let held_by (c : Card_types.card) = match c.status with Doing -> c.owner | Open | Waiting | Done | Parked -> None

(* The rules of the card itself, before any lease is asked: 3 with the holder when another agent has it in hand. *)
let rules (p : Project.t) a ((_, (c : Card_types.card)) as read) =
  let drawn m = List.exists (fun (x : Schematic.module_) -> x.id = m) p.schematic.modules in
  match (c.status, held_by c, a.module_) with
  | Done, _, _ ->
      let by = Option.value c.owner ~default:"nobody by name" in
      Error (1, sprintf "p8b: the card %s is done, closed by %s, and a done card stays done. Cut a follow-up and claim that." a.card by)
  | _, Some holder, None when holder <> a.agent -> Error (3, holder)
  | _, holder, Some _ when holder <> Some a.agent -> Error (1, sprintf "p8b: %s does not hold the card %s, so it cannot grow it" a.agent a.card)
  | _, _, Some m when not (drawn m) -> Error (1, sprintf "p8b: no module %s in the schematic. p8 extend takes a module, never a path." m)
  | _ -> Ok read

let checked (p : Project.t) a =
  match Board.read_card p.repo ~project:p.schematic.name a.card with
  | Error e -> Error (1, "p8b: could not read the board, so nothing was asked: " ^ e)
  | Ok None -> Error (1, "p8b: no such card " ^ a.card)
  | Ok (Some read) -> rules p a read

(* The card as the grant leaves it: a claim takes it, taking it up again if it waited; an extension grows its surface. *)
let granted (a : ask) (c : Card_types.card) ~now : Card_types.card =
  match a.module_ with
  | None ->
      let c = match c.waits_on with None -> c | Some _ -> { c with resumed = Some now; waits_on = None } in
      { c with status = Doing; owner = Some a.agent }
  | Some m when List.mem m c.surface -> c
  | Some m -> { c with surface = c.surface @ [ m ]; extended = Some (Option.value c.extended ~default:[] @ [ m ]) }

(* The guard of a grant, asked about the tip it would land on: no other card in hand there holds a module asked for, so of
   two cards taking one module at once only one wins. A tip it cannot read refuses, and says why in [unread]. *)
let free_at (p : Project.t) a ~wanted ~unread tip =
  match Board.cards_at p.repo ~project:p.schematic.name tip with
  | Error e -> unread := Some e; false
  | Ok cards -> not (List.exists (fun (h : Lease.hold) -> h.card <> a.card && List.mem h.module_ wanted) (Lease.holds cards))

let grant (p : Project.t) a (blob, c) ~wanted ~now =
  let body, say =
    match a.module_ with
    | None -> (Event_types.Claim { agent = a.agent; card = a.card }, sprintf "%s claimed %s" a.agent a.card)
    | Some m ->
        ( Event_types.Extend { agent = a.agent; card = a.card; module_ = m; why = a.why; granted = true; other = None; holder = None; left = None },
          sprintf "%s asked to extend %s into the module %s, granted: True" a.agent a.card m )
  in
  let unread = ref None in
  let guard = free_at p a ~wanted ~unread in
  let* wrote = Board.write_card ~guard ~follow:(follow p a) p.repo ~project:p.schematic.name ~blob:(Some blob) (granted a c ~now) (message a body say) in
  match !unread with Some e -> Error ("could not read the board's tip to grant on it: " ^ e) | None -> Ok wrote

(* After the write and a sync, another device may have claimed the card first: then this claim was dropped. *)
let settle (p : Project.t) a =
  sync p;
  match (a.module_, Board.read_card p.repo ~project:p.schematic.name a.card) with
  | _, Error e -> prerr_endline ("p8b: the ask was written, but the board could not be read back to confirm it: " ^ e); 1
  | Some m, Ok _ -> print_endline (sprintf "extended %s into the module %s." a.card m); 0
  | None, Ok card -> (
      match Option.bind card (fun (_, (c : Card_types.card)) -> c.owner) with
      | Some o when o = a.agent -> print_endline (sprintf "claimed %s." a.card); 0
      | o -> occupied p a (Option.value o ~default:"nobody"))

let asked (a : ask) (c : Card_types.card) = match a.module_ with Some m -> [ m ] | None -> c.surface

let rec attempt (p : Project.t) a ~tries =
  if tries = 0 then (prerr_endline "p8b: could not ask, the board kept changing"; 1)
  else
    match checked p a with
    | Error (3, holder) -> occupied p a holder
    | Error (code, said) -> prerr_endline said; code
    | Ok card -> decide p a card ~tries

(* The one decision, and what it says to write: the cards whose lease ran out first, each once, then the ask itself. *)
and decide p a (blob, c) ~tries =
  let now = Unix.gettimeofday () and term = term p.config.raw_config in
  let wanted = asked a c in
  match read_board p a.worked with
  | Error e -> prerr_endline ("p8b: could not read the board, so no lease was decided and nothing was taken: " ^ e); 1
  | Ok (seen, holds) -> (
      match Lease.ask ~step_cap_minutes:(step_cap p.config.raw_config ~term) ~now ~term_minutes:term seen ~holds ~card:a.card ~modules:wanted with
      | Lease.Refused held -> refuse p a seen ~now held
      | Lease.Granted -> written p a ~tries (grant p a (blob, c) ~wanted ~now)
      | Lease.Taken_over taken ->
          let then_grant all = if all then grant p a (blob, c) ~wanted ~now else Ok false in
          written p a ~tries (Result.bind (hand_all p a seen ~now ~term taken) then_grant))

and written p a ~tries = function
  | Ok true -> settle p a
  | Ok false -> attempt p a ~tries:(tries - 1)
  | Error e -> prerr_endline ("p8b: " ^ e); 1

let run p a =
  sync p;
  attempt p a ~tries:20
