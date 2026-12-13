type ask = { card : string; agent : string; module_ : string option; why : string; worked : (string * float) list; state_by : string option }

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
  let state_by = List.assoc_opt "state-by" opts in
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
  let* flashes = Board.flashes p.repo ~project in
  let* carried = carried p in
  Ok ({ Lease.events; flashes; worked; carried }, Lease.holds cards)

let set k v = function `Assoc kv -> `Assoc (List.remove_assoc k kv @ [ (k, v) ]) | j -> j
let drop k = function `Assoc kv -> `Assoc (List.remove_assoc k kv) | j -> j
let strings l = `List (List.map (fun s -> `String s) l)
let message (a : ask) ?(card = a.card) kind fields say = { Board.kind; agent = Some a.agent; card = Some card; fields; say }
(* The state file every board commit carries, written by the tool that asked, its one writer: [<tool> state-file]. *)
let state_file (tool : string) ~parent ~files ~event =
  let changed = List.map (fun (path, blob) -> path ^ "=" ^ blob) files in
  let args = ("state-file" :: Option.fold ~none:[] ~some:(fun c -> [ "--parent"; c ]) parent) @ ("--changed" :: changed) in
  let r = Proc.run ~stdin:event tool args in
  if r.code = 0 then Ok r.out else Error (sprintf "%s state-file could not write the board's state.json: %s" tool (String.trim r.err))

let follow (p : Project.t) (a : ask) =
  Option.fold a.state_by ~none:[] ~some:(fun tool -> [ { Board.path = p.schematic.name ^ "/state.json"; write = state_file tool } ])

let warn = function Ok _ -> () | Error e -> prerr_endline ("p8b: " ^ e)

let sync (p : Project.t) =
  match Board.sync p.repo with
  | Ok dropped -> List.iter (fun s -> print_endline ("dropped on sync, origin had changed what it wrote first: " ^ s)) dropped
  | Error e -> prerr_endline ("p8b: origin could not be reached, so this works on the local board: " ^ e)

(* What a card whose lease ran out carries about it, in the shape of the record a hand-back writes (parking.py). *)
let back (a : ask) (seen : Lease.seen) ~now ~term (h : Lease.hold) outcome =
  let quiet = Option.map (fun t -> truncate ((now -. t) /. 60.)) (Lease.last_heard seen ~holder:h.holder ~card:h.card) in
  let flash = List.find_opt (fun f -> Jx.str_opt f "agent" = Some h.holder && Jx.str_opt f "card" = Some h.card) seen.flashes in
  let from k = Option.fold ~none:`Null ~some:(fun f -> Jx.field f k) flash in
  let silent = sprintf "%s was silent on it for %s, past the %d of flow.lease_minutes" h.holder (minutes (Option.value quiet ~default:0)) term in
  let wanted = sprintf "%s wanted the module %s" a.agent h.module_ in
  let why =
    match outcome with
    | Lease.Handed_back -> sprintf "its lease ran out: %s, and %s" silent wanted
    | Lease.Closed -> sprintf "its work is in, committed under its Card line and verified, and its lease ran out: %s, and %s" silent wanted
  in
  [ ("held_by", `String h.holder); ("by", `String a.agent); ("why", `String why);
    ("silent_minutes", Option.fold ~none:`Null ~some:(fun m -> `Int m) quiet); ("step", from "step"); ("of", from "of"); ("note", from "note") ]

(* One card whose lease ran out, written once. False when the card changed since it was read, so the ask starts again. *)
let hand_over (p : Project.t) a seen ~now ~term ((h : Lease.hold), outcome) =
  let project = p.schematic.name in
  match Board.read_card p.repo ~project h.card with
  | Error e -> Error e
  | Ok (Some (blob, c)) when Jx.str_opt c "status" = Some "doing" ->
      let record = back a seen ~now ~term h outcome in
      let why = Jx.str (`Assoc record) "why" in
      let data, kind, say, line =
        match outcome with
        | Lease.Handed_back ->
            ( set "owner" `Null (set "status" (`String "open") (set "handed_back" (`Assoc record) (drop "resumed" c))), "handed_back",
              sprintf "%s handed %s back, held by %s" a.agent h.card h.holder, "took over an expired lease: " ^ why )
        | Lease.Closed ->
            ( set "status" (`String "done") (set "closed_by" (`Assoc record) c), "done",
              sprintf "%s closed %s for %s, whose work is in" a.agent h.card h.holder, sprintf "closed %s for %s: %s" h.card h.holder why )
      in
      let* wrote = Board.write_card ~follow:(follow p a) p.repo ~project ~card:h.card ~blob:(Some blob) data (message a ~card:h.card kind record say) in
      if wrote then print_endline line;
      Ok wrote
  | Ok _ -> Ok true

(* Each card once: every hold of one card has the same outcome. *)
let hand_all p a seen ~now ~term taken =
  let once acc ((h : Lease.hold), o) = if List.exists (fun ((g : Lease.hold), _) -> g.card = h.card) acc then acc else acc @ [ (h, o) ] in
  List.fold_left (fun acc x -> match acc with Ok true -> hand_over p a seen ~now ~term x | stop -> stop) (Ok true) (List.fold_left once [] taken)

let occupied (p : Project.t) a holder =
  warn (Board.record ~follow:(follow p a) p.repo ~project:p.schematic.name (message a "occupied" [ ("holder", `String holder) ] (sprintf "%s found %s already on %s" a.agent holder a.card)));
  print_endline (sprintf "occupied by %s. Delegate to them or take other work." holder);
  3

let refuse (p : Project.t) a seen ~now held =
  let (h : Lease.hold), _ = List.hd held in
  let m =
    match a.module_ with
    | None -> message a ~card:h.card "occupied" [ ("holder", `String h.holder); ("module", `String h.module_); ("wanted", `String a.card) ] (sprintf "%s found %s already on %s" a.agent h.holder h.card)
    | Some m ->
        message a "extend" [ ("module", `String m); ("why", `String a.why); ("granted", `Bool false); ("other", `String h.card); ("holder", `String h.holder) ]
          (sprintf "%s asked to extend %s into the module %s, granted: False" a.agent a.card m)
  in
  warn (Board.record ~follow:(follow p a) p.repo ~project:p.schematic.name m);
  sync p;
  List.iter (fun x -> print_endline (refusal seen ~now x)) held;
  print_endline (sprintf "nothing was taken. Ask for what you need in it: p8 need <path> --agent %s --why \"...\"" a.agent);
  3

let doing c = Jx.str_opt c "status" = Some "doing"

(* The rules of the card itself, before any lease is asked. *)
let checked (p : Project.t) a =
  let drawn m = List.exists (fun (x : Schematic.module_) -> x.id = m) p.schematic.modules in
  match (Board.read_card p.repo ~project:p.schematic.name a.card, a.module_) with
  | Error e, _ -> Error (1, "p8b: could not read the board, so nothing was asked: " ^ e)
  | Ok None, _ -> Error (1, "p8b: no such card " ^ a.card)
  | Ok (Some (_, c)), _ when Jx.str_opt c "status" = Some "done" ->
      Error (1, sprintf "p8b: the card %s is done, closed by %s, and a done card stays done. Cut a follow-up and claim that." a.card (Jx.str c "owner"))
  | Ok (Some (_, c)), None when doing c && Jx.str_opt c "owner" <> None && Jx.str_opt c "owner" <> Some a.agent -> Error (3, Jx.str c "owner")
  | Ok (Some (_, c)), Some _ when not (doing c && Jx.str_opt c "owner" = Some a.agent) -> Error (1, sprintf "p8b: %s does not hold the card %s, so it cannot grow it" a.agent a.card)
  | Ok (Some _), Some m when not (drawn m) -> Error (1, sprintf "p8b: no module %s in the schematic. p8 extend takes a module, never a path." m)
  | Ok (Some (blob, c)), _ -> Ok (blob, c)

let granted (a : ask) c ~now =
  match a.module_ with
  | None ->
      let c = if Jx.field c "waits_on" = `Null then c else set "resumed" (`Float now) (drop "waits_on" c) in
      set "status" (`String "doing") (set "owner" (`String a.agent) c)
  | Some m when List.mem m (Jx.strings c "surface") -> c
  | Some m -> set "surface" (strings (Jx.strings c "surface" @ [ m ])) (set "extended" (strings (Jx.strings c "extended" @ [ m ])) c)

(* The guard of a grant, asked about the tip it would land on: no other card in hand there holds a module asked for, so of
   two cards taking one module at once only one wins. A tip it cannot read refuses, and says why in [unread]. *)
let free_at (p : Project.t) a ~wanted ~unread tip =
  match Board.cards_at p.repo ~project:p.schematic.name tip with
  | Error e -> unread := Some e; false
  | Ok cards -> not (List.exists (fun (h : Lease.hold) -> h.card <> a.card && List.mem h.module_ wanted) (Lease.holds cards))

let grant (p : Project.t) a (blob, c) ~wanted ~now =
  let kind, fields, say =
    match a.module_ with
    | None -> ("claim", [], sprintf "%s claimed %s" a.agent a.card)
    | Some m -> ("extend", [ ("module", `String m); ("why", `String a.why); ("granted", `Bool true) ], sprintf "%s asked to extend %s into the module %s, granted: True" a.agent a.card m)
  in
  let unread = ref None in
  let guard = free_at p a ~wanted ~unread in
  let* wrote = Board.write_card ~guard ~follow:(follow p a) p.repo ~project:p.schematic.name ~card:a.card ~blob:(Some blob) (granted a c ~now) (message a kind fields say) in
  match !unread with Some e -> Error ("could not read the board's tip to grant on it: " ^ e) | None -> Ok wrote

(* After the write and a sync, another device may have claimed the card first: then this claim was dropped. *)
let settle (p : Project.t) a =
  sync p;
  match (a.module_, Board.read_card p.repo ~project:p.schematic.name a.card) with
  | _, Error e -> prerr_endline ("p8b: the ask was written, but the board could not be read back to confirm it: " ^ e); 1
  | Some m, Ok _ -> print_endline (sprintf "extended %s into the module %s." a.card m); 0
  | None, Ok card -> (
      match Option.bind card (fun (_, c) -> Jx.str_opt c "owner") with
      | Some o when o = a.agent -> print_endline (sprintf "claimed %s." a.card); 0
      | o -> occupied p a (Option.value o ~default:"nobody"))

let asked (a : ask) c = match a.module_ with Some m -> [ m ] | None -> Jx.strings c "surface"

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
