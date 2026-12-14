open Asking_words

type nonrec ask = ask

let ( let* ) = Result.bind
let sprintf = Printf.sprintf

let usage =
  [ ("claim", "claim <card> --agent A: take a card, and the contract of each module it was cut with, once the lease decides");
    ("extend", "extend <card> <module> --agent A --why W: grow where a card you hold may work by one module");
    ("open", "open <card> --agent A [--file P]... [--contract M]...: lease files, or a module's contract, once the lease decides");
    ("release", "release <card> --agent A --file P... --why W: give the leases on these files back, on a commit or a drop") ]

let split args =
  let named = [ "--agent"; "--why"; "--worked"; "--project"; "--state-by"; "--file"; "--contract" ] in
  let rec go opts pos = function
    | [] -> Ok (List.rev opts, List.rev pos)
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

let every k opts = List.filter_map (fun (n, v) -> if n = k then Some v else None) opts

let want_of opts pos =
  let why = Option.value (List.assoc_opt "why" opts) ~default:"" in
  let things = List.map (fun p -> Lease.File p) (every "file" opts) @ List.map (fun m -> Lease.Contract m) (every "contract" opts) in
  match pos with
  | [ "claim"; card ] -> Ok (card, Claim)
  | [ "extend"; _; _ ] when why = "" -> Error "say why the card needs the module: --why \"...\""
  | [ "extend"; card; m ] -> Ok (card, Extend { module_ = m; why })
  | [ "open"; _ ] when things = [] -> Error "say what to lease: --file <path> or --contract <module>, once for each"
  | [ "open"; card ] -> Ok (card, Lease things)
  | [ "release"; _ ] when every "file" opts = [] || why = "" -> Error "say which files go back and why: --file <path>... --why \"...\""
  | [ "release"; card ] -> Ok (card, Release { files = every "file" opts; why })
  | _ -> Error "say what is asked: p8b claim, extend, open or release <card> --agent A"

let parse args =
  let* opts, pos = split args in
  let get k = Option.value (List.assoc_opt k opts) ~default:"" in
  let* worked = worked (get "worked") in
  let* card, want = want_of opts pos in
  if get "agent" = "" then Error "say who asks: --agent <name>"
  else Ok ((if get "project" = "" then "." else get "project"), { card; agent = get "agent"; want; worked; state_by = every "state-by" opts })

(* [flow.quiet_minutes]: how long a holder may be quiet before it counts as stopped and its leases free, 10 when unset. *)
let term config = match Jx.int_opt (Jx.field config "flow") "quiet_minutes" with Some n when n > 0 -> n | _ -> 10

let step_cap config = match Jx.int_opt (Jx.field config "flow") "step_cap_minutes" with Some n when n > 0 -> n | _ -> 100

let refusal = Asking_words.refusal

let message (a : ask) (body, say) = { Board.author = a.agent; body; say }

(* The state file every board commit carries, written by the tool that asked, its one writer: [<tool> state-file]. *)
let state_file (tool : string) (words : string list) ~parent ~files ~event =
  let changed = List.map (fun (path, blob) -> path ^ "=" ^ blob) files in
  let args = ("state-file" :: Option.fold ~none:[] ~some:(fun c -> [ "--parent"; c ]) parent) @ ("--changed" :: changed) in
  let named = String.concat " " (tool :: words) in
  match Proc.run ~stdin:event tool (words @ args) with
  | Ok printed -> Ok printed.Proc.out
  | Error (f : Proc.failure) ->
      Error (sprintf "%s state-file could not write the board's state.json: %s" named (String.trim f.printed.Proc.err))

let follow (p : Project.t) (a : ask) =
  match a.state_by with
  | [] -> []
  | tool :: words -> [ { Board.path = p.schematic.name ^ "/state.json"; write = state_file tool words } ]

let warn = function Ok _ -> () | Error e -> prerr_endline ("p8b: " ^ e)

let taken_files (holds : Lease.hold list) ~card =
  List.filter_map (fun (h : Lease.hold) -> match h.thing with Lease.File p when h.card = card -> Some p | Lease.File _ | Lease.Contract _ -> None) holds

(* One card one of whose leases ran out, written once. False when the card changed since it was read, so the ask starts again. *)
let hand_over (p : Project.t) a seen ~now ~term ~taken ((h : Lease.hold), outcome) =
  let project = p.schematic.name in
  match Board.read_card p.repo ~project h.card with
  | Error e -> Error e
  | Ok (Some (blob, c)) when Lease.holds [ c ] <> [] ->
      let card, body, say, line = ended a h ~taken:(taken_files taken ~card:h.card) c (back a seen ~now ~term h outcome) outcome in
      let* wrote = Board.write_card ~follow:(follow p a) p.repo ~project ~blob:(Some blob) card (message a (body, say)) in
      if wrote then print_endline line;
      Ok wrote
  | Ok (Some _ | None) -> Ok true

(* Each card once: every hold of one card has the same outcome. *)
let hand_all p a seen ~now ~term taken =
  let holds = List.map fst taken in
  let once acc ((h : Lease.hold), o) = if List.exists (fun ((g : Lease.hold), _) -> g.card = h.card) acc then acc else acc @ [ (h, o) ] in
  let step acc x = match acc with Ok true -> hand_over p a seen ~now ~term ~taken:holds x | stop -> stop in
  List.fold_left step (Ok true) (List.fold_left once [] taken)

let occupied (p : Project.t) a holder =
  let event = Event_types.Occupied { agent = a.agent; card = a.card; holder; module_ = None; path = None; wanted = None; left = None } in
  warn (Board.record ~follow:(follow p a) p.repo ~project:p.schematic.name (message a (event, sprintf "%s found %s already on %s" a.agent holder a.card)));
  print_endline (sprintf "occupied by %s. Delegate to them or take other work." holder);
  3

let refuse (p : Project.t) a seen ~now held =
  (match held with first :: _ -> warn (Board.record ~follow:(follow p a) p.repo ~project:p.schematic.name (message a (refused_event a first))) | [] -> ());
  let ground = Ground.sync p ~state_by:a.state_by in
  List.iter (fun x -> print_endline (refusal seen ~now x)) held;
  Ground.written_on ground;
  print_endline (sprintf "nothing was taken. Ask for what you need in it: p8 need <path> --agent %s --why \"...\"" a.agent);
  Option.iter print_endline (Asking_words.wait_offer a held);
  3

let held_by (c : Card_types.card) = match c.status with Doing -> c.owner | Open | Waiting | Done | Parked -> None

(* The rules of the card itself, before any lease is asked: 3 with the holder when another agent has it in hand. *)
let rules (p : Project.t) a ((_, (c : Card_types.card)) as read) =
  let drawn m = List.exists (fun (x : Schematic.module_) -> x.id = m) p.schematic.modules in
  match (c.status, held_by c, a.want) with
  | Done, _, _ ->
      let by = Option.value c.owner ~default:"nobody by name" in
      Error (1, sprintf "p8b: the card %s is done, closed by %s, and a done card stays done. Cut a follow-up and claim that." a.card by)
  | _, Some holder, Claim when holder <> a.agent -> Error (3, holder)
  | _, holder, (Extend _ | Lease _ | Release _) when holder <> Some a.agent ->
      Error (1, sprintf "p8b: %s does not hold the card %s, so it cannot ask on it" a.agent a.card)
  | _, _, Extend { module_ = m; _ } when not (drawn m) -> Error (1, sprintf "p8b: no module %s in the schematic. p8 extend takes a module, never a path." m)
  | _ -> Ok read

let checked (p : Project.t) a =
  match Board.read_card p.repo ~project:p.schematic.name a.card with
  | Error e -> Error (1, "p8b: could not read the board, so nothing was asked: " ^ e)
  | Ok None -> Error (1, "p8b: no such card " ^ a.card)
  | Ok (Some read) -> rules p a read

(* The guard of a grant, asked about the tip it would land on: no other card there holds a thing asked for, so of two
   cards taking one file at once only one wins. A tip it cannot read refuses, and says why in [unread]. *)
let free_at (p : Project.t) a ~wanted ~unread tip =
  match Board.cards_at p.repo ~project:p.schematic.name tip with
  | Error e -> unread := Some e; false
  | Ok cards -> not (List.exists (fun (h : Lease.hold) -> h.card <> a.card && List.mem h.thing wanted) (Lease.holds cards))

let grant (p : Project.t) a (blob, c) ~wanted ~now =
  let unread = ref None in
  let guard = free_at p a ~wanted ~unread in
  let project = p.schematic.name in
  let* wrote = Board.write_card ~guard ~follow:(follow p a) ~leases:(leases a c ~project) p.repo ~project ~blob:(Some blob) (granted a c ~now) (message a (grant_event a)) in
  match !unread with Some e -> Error ("could not read the board's tip to grant on it: " ^ e) | None -> Ok wrote

let said (a : ask) =
  match a.want with
  | Claim -> sprintf "claimed %s." a.card
  | Extend { module_ = m; _ } -> sprintf "extended %s into the module %s." a.card m
  | Lease ts -> sprintf "leased %s to %s." (String.concat ", " (List.map thing_words ts)) a.card
  | Release { files; _ } -> sprintf "released %s from %s." (String.concat ", " files) a.card

let rec attempt (p : Project.t) a ~tries =
  if tries = 0 then (prerr_endline "p8b: could not ask, the board kept changing"; 1)
  else
    match checked p a with
    | Error (3, holder) -> occupied p a holder
    | Error (code, said) -> prerr_endline said; code
    | Ok card -> decide p a card ~tries

(* The one decision, and what it says to write: the cards whose lease ran out first, each once, then the ask itself. *)
and decide p a (blob, c) ~tries =
  let term = term p.config.raw_config in
  let wanted = things a c in
  match Result.bind (Clock.now ()) (fun now -> Result.map (fun read -> (now, read)) (Ground.read_board p a.worked)) with
  | Error e -> prerr_endline ("p8b: could not read the clock or the board, so no lease was decided and nothing was taken: " ^ e); 1
  | Ok (now, (seen, holds)) -> (
      match Lease.ask ~step_cap_minutes:(step_cap p.config.raw_config) ~now ~term_minutes:term seen ~holds ~card:a.card ~things:wanted with
      | Lease.Refused held -> refuse p a seen ~now held
      | Lease.Granted -> written p a ~tries (grant p a (blob, c) ~wanted ~now)
      | Lease.Taken_over taken ->
          let then_grant all = if all then grant p a (blob, c) ~wanted ~now else Ok false in
          written p a ~tries (Result.bind (hand_all p a seen ~now ~term taken) then_grant))

and written p a ~tries = function
  | Ok true -> settle p a ~tries
  | Ok false -> attempt p a ~tries:(tries - 1)
  | Error e -> prerr_endline ("p8b: " ^ e); 1

(* After the write and a sync, another device may have claimed the card first: then this claim was dropped. A claim or a
   lease another clone was granted first is asked for again on the board the sync brought, so the one refusal names that
   holder and when its lease runs out, and is queued for, as a refusal before any write is. *)
and settle (p : Project.t) a ~tries =
  let ground = Ground.sync p ~state_by:a.state_by in
  Ground.written_on ground;
  match (a.want, Board.read_card p.repo ~project:p.schematic.name a.card) with
  | _, Error e -> prerr_endline ("p8b: the ask was written, but the board could not be read back to confirm it: " ^ e); 1
  | Lease ts, Ok (Some (_, c)) when not (kept a c) ->
      let what = String.concat ", " (List.map thing_words ts) in
      print_endline (sprintf "dropped: another clone was granted %s first, and origin's board keeps that grant. Asked again on that board:" what);
      attempt p a ~tries:(tries - 1)
  | (Extend _ | Lease _ | Release _), Ok _ -> print_endline (said a); 0
  | Claim, Ok card -> (
      match Option.bind card (fun (_, (c : Card_types.card)) -> c.owner) with
      | Some o when o = a.agent -> print_endline (said a); 0
      | Some o -> occupied p a o
      | None ->
          print_endline (sprintf "dropped: another clone claimed a contract of %s first, and origin's board keeps that claim. Asked again on that board:" a.card);
          attempt p a ~tries:(tries - 1))

let run p a =
  let ground = Ground.sync p ~state_by:a.state_by in
  let code = attempt p a ~tries:20 in
  Ground.decided_on ground;
  code
