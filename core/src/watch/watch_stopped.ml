(* until: when the holder counts as stopped if nothing more is heard from it. words: the last it said of its work.
   commits: how many the record holds of the card, 0 while it has a file open, so that work goes on. *)
type hand = { card : string; holder : string; last : float; until : float; words : string option; commits : int }

let ( let* ) = Result.bind
let sprintf = Printf.sprintf

(* Words as one line, whatever they hold. *)
let one_line = String.map (fun c -> if Char.code c < 32 || Char.code c = 127 then ' ' else c)

let at_step step of_ note = if of_ > 0 then sprintf "step %d of %d, %s" step of_ note else note

(* What a p8 up to 0.0.19 flashed by itself. Those flashes did not say who wrote them, so they are known by their words.
   The list is closed: a flash written since says it in [doing]. The tool's heliograph holds the same one. *)
let by_the_tool note =
  String.starts_with ~prefix:"at work: p8 " note
  || (String.starts_with ~prefix:"p8b " note && String.ends_with ~suffix:" running" note)
  || List.mem note [ "verifying a commit"; "delivering a pull request"; "following the trunk"; "waiting for what it was refused" ]

(* A need names the card of the file it asks for, and a note may name none: both are of this card since it was taken. *)
let words (seen : Lease.seen) ~holder ~card =
  let claimed since (e : Git.event) = if e.kind = Git.Claim && e.agent = Some holder && e.card = Some card then e.t else since in
  let since = List.fold_left claimed infinity seen.events in
  let said (e : Git.event) =
    match Event_types.event_of_json e.json with
    | Ok { body = Progress p; _ } when p.agent = holder && p.card = card -> Some (e.t, at_step p.step p.of_ p.note)
    | Ok { body = Note n; _ } when n.agent = holder && (n.card = Some card || (n.card = None && e.t >= since)) -> Some (e.t, n.text)
    | Ok { body = Need n; _ } when n.agent = holder && (n.card = Some card || e.t >= since) -> Some (e.t, sprintf "it asked for %s: %s" n.path n.why)
    | _ -> None
  in
  let flashed (f : Flash_types.flash) =
    if f.agent <> holder || f.card <> card || f.note = "" || (f.doing = None && by_the_tool f.note) then None
    else Some (Option.value f.said ~default:f.t, at_step f.step f.of_ f.note)
  in
  let newest best (t, w) = match best with Some (b, _) when b >= t -> best | _ -> Some (t, w) in
  List.filter_map said seen.events @ List.filter_map flashed seen.flashes |> List.fold_left newest None |> Option.map (fun (_, w) -> one_line w)

(* The commits the record holds of a card, without any that was taken back. A short hash grows with the history. *)
let committed (events : Git.event list) card =
  let sha (e : Git.event) = Jx.str e.json "commit" in
  let of_kind kind = List.filter (fun (e : Git.event) -> e.kind = kind && e.card = Some card && sha e <> "") events in
  let back = List.map sha (of_kind Git.Taken_back) in
  let same a b = String.starts_with ~prefix:a b || String.starts_with ~prefix:b a in
  List.filter (fun e -> not (List.exists (same (sha e)) back)) (of_kind Git.Commit)

let in_hand ~term ~cap (seen : Lease.seen) cards =
  let hand (c : Card_types.card) =
    match (c.status, c.owner) with
    | Doing, Some holder ->
        let until last =
          let quiet = last +. (float_of_int term *. 60.) in
          match Lease.declared seen ~holder ~card:c.id with
          | Some s -> Float.max quiet (s.declared +. (Float.min s.minutes (float_of_int cap) *. 60.))
          | None -> quiet
        in
        let heard = Lease.last_heard seen ~holder ~card:c.id in
        Option.map (fun last -> { card = c.id; holder; last; until = until last; words = words seen ~holder ~card:c.id;
            commits = (if Option.value c.files ~default:[] = [] then List.length (committed seen.events c.id) else 0) }) heard
    | _ -> None
  in
  List.filter_map hand cards

let line ~landed ~now h =
  let said = match h.words with Some w -> "The last it said: " ^ w | None -> "It left no word why" in
  let next =
    if landed then sprintf "The work is finished: origin's trunk holds its commit, and the card waits to be closed, in a clone that followed the trunk: p8 done %s --agent %s" h.card h.holder
    else sprintf "Wake it, or give the card to another and say why: p8 hand-back %s --agent <you> --why \"...\"" h.card in
  sprintf "stopped: %s on the card %s, with no sign for %.0f minutes. %s. %s" h.holder h.card (Float.trunc ((now -. h.last) /. 60.)) said next

(* When a scratch space last changed. A copy saved by an agent of this machine is a sign of it that no branch holds. *)
let rec changed path =
  match Unix.lstat path with
  | exception Unix.Unix_error _ -> 0.
  | { st_kind = S_DIR; st_mtime; _ } ->
      let inside = try Sys.readdir path with Sys_error _ -> [||] in
      Array.fold_left (fun t f -> Float.max t (changed (Filename.concat path f))) st_mtime inside
  | s -> s.st_mtime

let flow (p : Project.t) key default =
  match Jx.int_opt (Jx.field p.config.raw_config "flow") key with Some n when n > 0 -> n | _ -> default

let term p = flow p "quiet_minutes" 10

let read (p : Project.t) ~at ~now cards =
  if not (List.exists (fun (c : Card_types.card) -> c.status = Doing) cards) then Ok []
  else
    let project = p.schematic.name in
    let* events = Git.events_at p.repo ~project at in
    let* flashes = Board.latest_flashes p.repo ~project in
    let space (c : Card_types.card) = (c.id, changed (String.concat "/" [ p.git_dir; "p8"; "scratch"; c.id ])) in
    let worked = List.filter (fun (_, t) -> t > 0. && t <= now) (List.map space cards) in
    Ok (in_hand ~term:(term p) ~cap:(flow p "step_cap_minutes" 100) { Lease.events; flashes; worked; carried = [] } cards)

let trunk = "refs/remotes/origin/main"

(* The card each Card line of these commits names, one for each line. None when there is no such trunk to ask, or when
   this clone holds only a part of its history. *)
let carried ?(commits = trunk) (p : Project.t) =
  let card l = if String.starts_with ~prefix:"Card: " l then Some (String.trim (String.sub l 6 (String.length l - 6))) else None in
  if Sys.file_exists (Filename.concat p.git_dir "shallow") then None
  else
    match Git.read p.root [ "log"; "--full-history"; "--format=%B"; commits; "--"; "." ] with
    | Error _ -> None
    | Ok log -> Some (List.filter_map card (String.split_on_char '\n' log))

let landed (p : Project.t) hands =
  match List.filter (fun h -> h.commits > 0) hands with
  | [] -> []
  | owing ->
      let carried = Option.value (carried p) ~default:[] in
      let count h = List.length (List.filter (( = ) h.card) carried) in
      List.filter_map (fun h -> if count h >= h.commits then Some h.card else None) owing
