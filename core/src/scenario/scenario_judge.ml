module F = Scenario_facts
module R = Scenario_run
module A = Scenario_agent

type invariant = { name : string; held : bool; detail : string list }

type agent = {
  name : string;
  to_land : float option;
  blocked : float;
  blocked_on : (string * float) list;
  idle : float;
  refusals : int;
  failures : int;
  said : string list;
  warned : string list;
  landed : int;
  redone : int;
  commands : int;
  board_writes : int;
  rounds_max : int;
  rounds_mean : float;
}

type t = {
  id : string;
  title : string;
  clock : Scenario.clock;
  real_seconds : float;
  cpu_seconds : float;
  scenario_seconds : float;
  timed_out : bool;
  agents : agent list;
  escapes : int;
  first_named : float option;
  orphaned : int;
  lost : int;
  stolen : int;
  invariants : invariant list;
  expectations : (string * bool) list;
}

let invariant name problems = { name; held = problems = []; detail = problems }
let opt = function Some s -> s | None -> "-"

(* What a card in hand holds. Where the tool leases files and contracts (a card on the board carries either), each
   file and each contract; where it leases modules, each module of the surface, its files and contract with it. *)
let holdings ~leases_files (c : F.held) =
  if leases_files then
    List.map (fun p -> "file " ^ p) (Option.value c.files ~default:[]) @ List.map (fun m -> "contract " ^ m) (Option.value c.contract ~default:[])
  else List.map (fun m -> "module " ^ m) c.surface

(* After every board commit, a file or contract (or a module, where modules are leased) held by two cards in hand. *)
let one_holder (f : F.t) =
  let leases_files = List.exists (fun (s : F.snapshot) -> List.exists (fun (c : F.held) -> c.files <> None || c.contract <> None) s.cards) f.snapshots in
  let twice (s : F.snapshot) =
    let doing = List.filter (fun (c : F.held) -> c.status = Card_types.Doing && c.owner <> None) s.cards in
    let held_by_other (c : F.held) h = List.find_opt (fun (d : F.held) -> d.card > c.card && List.mem h (holdings ~leases_files d)) doing in
    List.concat_map
      (fun (c : F.held) ->
        List.filter_map
          (fun h -> Option.map (fun (d : F.held) -> Printf.sprintf "%s held by %s on %s and by %s on %s at %.0f" h (opt c.owner) c.card (opt d.owner) d.card s.t) (held_by_other c h))
          (holdings ~leases_files c))
      doing
  in
  invariant "one holder" (List.sort_uniq compare (List.concat_map twice f.snapshots))

(* A commit of the board and a commit of origin's main are the same work when a landing replayed it: the patch id
   is the same change, whatever hash the replay gave it. *)
let same_work (r : F.recorded) (l : F.landed) = String.starts_with ~prefix:r.commit l.sha || (l.patch <> None && l.patch = r.patch)

(* A cutting commit is no commit of a card: p8 cut draws the card and the board records it as opened by the same
   agent, so that event is its record, and the commit names the card in its Cut trailer. *)
let drawn (f : F.t) (l : F.landed) =
  match l.cut with
  | None -> false
  | Some card -> List.exists (fun (w : F.written) -> w.kind = Git.Open && w.card = Some card && w.agent = l.agent) f.written

let recorded (f : F.t) =
  let unrecorded (l : F.landed) =
    if List.exists (fun r -> same_work r l) f.recorded || drawn f l then None
    else Some (Printf.sprintf "%s (card %s) has no commit event" (String.sub l.sha 0 8) (opt l.card))
  in
  invariant "recorded" (List.filter_map unrecorded f.landed)

(* What the agent spent and did not keep, counted in commits the board records. One the board says was taken back
   bought a verification and left nothing. One it recorded that no commit of origin's main carries was thrown away
   at delivery. A commit recorded again because a landing replayed it carries the same content as the one on main,
   by its patch id, so it is the same work and is not counted. *)
let redone (f : F.t) name =
  let taken_back (w : F.written) = w.kind = Git.Taken_back && w.agent = Some name in
  let thrown (r : F.recorded) = r.agent = name && not (List.exists (same_work r) f.landed) in
  List.length (List.filter taken_back f.written) + List.length (List.filter thrown f.recorded)

(* A text whose every line the founding did not have is in the trunk's file, or a clone's, was taken in by a merge. *)
let merged (f : F.t) (w : A.write) =
  let lines t = List.filter (fun l -> String.trim l <> "") (String.split_on_char '\n' t) in
  let base = lines (Option.value (List.assoc_opt w.path f.founded) ~default:"") in
  let own = List.filter (fun l -> not (List.mem l base)) (lines w.text) in
  let holds (p, t) = p = w.path && List.for_all (fun l -> List.mem l (lines t)) own in
  List.exists holds f.on_trunk || List.exists holds f.shared

let survives (f : F.t) ((w : A.write), blob) =
  List.mem blob f.blobs || merged f w
  || List.exists (fun (c : F.copy) -> c.path = w.path && c.text = w.text) f.copies
  || List.exists (fun (p, t) -> p = w.path && t = w.text) f.shared

(* Only the last text an agent wrote to a path is work it means to keep. *)
let last_writes blobs =
  List.filter (fun ((w : A.write), _) -> not (List.exists (fun ((v : A.write), _) -> v.by = w.by && v.path = w.path && v.at > w.at) blobs)) blobs

(* A derived file is rebuilt from its sources at every landing, so what an agent wrote in it was never its work to keep. *)
let lost (s : Scenario.t) f blobs =
  let kept = List.filter (fun ((w : A.write), _) -> not (List.exists (fun (d : Scenario.derived) -> d.path = w.path) s.derived)) (last_writes blobs) in
  invariant "no lost work"
    (List.filter_map (fun ((w : A.write), b) -> if survives f (w, b) then None else Some (Printf.sprintf "%s's %s on %s" w.by w.path w.card)) kept)

(* An agent acts from its first step until it stops, is killed, or its last step ends. *)
let acting (run : R.t) name at =
  let mine = List.filter (fun (e : R.entry) -> e.agent = name) run.entries in
  let ends (e : R.entry) = e.verb = Scenario.Stop || e.outcome = Scenario_verdict.Killed in
  match (mine, List.find_opt ends mine) with
  | [], _ -> false
  | first :: _, Some e -> first.started <= at && at < e.ended
  | first :: _, None -> first.started <= at && at <= List.fold_left (fun m (e : R.entry) -> Float.max m e.ended) 0. mine

let stolen run (f : F.t) =
  invariant "no stolen live lease"
    (List.filter_map
       (fun (k : F.takeover) -> if acting run k.held_by k.at then Some (Printf.sprintf "%s took %s from %s, who was acting" k.by k.card k.held_by) else None)
       f.takeovers)

let board_kind (v : Scenario.verb) : Git.kind option =
  match v with
  | Cut _ -> Some Open
  | Claim _ -> Some Claim
  | Extend _ -> Some Extend
  | Done _ -> Some Done
  | Hand_back _ -> Some Handed_back
  | Need _ -> Some Need
  | Step _ -> Some Progress
  | Write _ | Insert _ | Put _ | Commit _ | Land | Follow | Sync | Flash _ | Stop | Kill _ | Offline | Online | Rebase_trunk -> None

let card_of (v : Scenario.verb) =
  match v with
  | Claim c | Done c | Hand_back c | Step { card = c; _ } | Extend { card = c; _ } | Cut { card = c; _ } -> Some c
  | Need _ | Write _ | Insert _ | Put _ | Commit _ | Land | Follow | Sync | Flash _ | Stop | Kill _ | Offline | Online | Rebase_trunk -> None

let stale (run : R.t) (f : F.t) =
  let on_board (e : R.entry) k =
    List.exists (fun (x : F.written) -> x.kind = k && x.agent = Some e.agent && (card_of e.verb = None || x.card = card_of e.verb)) f.written
  in
  let lost_write (e : R.entry) =
    match board_kind e.verb with
    | Some k when e.outcome = Scenario_verdict.Ok_ && not (on_board e k) ->
        Some (Printf.sprintf "%s was told its %s on line %d succeeded, and origin's board has no such event" e.agent (Git.kind_name k) e.line)
    | Some _ | None -> None
  in
  invariant "no stale decision" (List.filter_map lost_write run.entries)

let invariants s run f blobs = [ one_holder f; recorded f; lost s f blobs; stolen run f; stale run f ]

(* What a command that succeeded still said was wrong: the tool's own lines, which start "p8:". *)
let warned (e : R.entry) =
  if e.outcome <> Scenario_verdict.Ok_ then []
  else
    List.filter_map
      (fun l -> if String.starts_with ~prefix:"p8:" l || String.starts_with ~prefix:"p8b:" l then Some (Printf.sprintf "line %d: %s" e.line l) else None)
      (String.split_on_char '\n' e.output)

let agent (run : R.t) (f : F.t) (a : A.t) =
  let rounds = Option.value (List.assoc_opt a.name f.rounds) ~default:[] in
  let mine = List.filter (fun (e : R.entry) -> e.agent = a.name) run.entries in
  let said (e : R.entry) = match e.outcome with Scenario_verdict.Failed l -> Some (Printf.sprintf "line %d: %s" e.line l) | Ok_ | Refused _ | Trunk_moved | Killed -> None in
  let to_land = match (a.first, a.landed) with Some f0, last :: _ -> Some (last -. f0) | _, [] | None, _ -> None in
  { name = a.name; to_land; blocked = A.waited a Blocked; blocked_on = A.waited_on a; idle = A.waited a Idle; refusals = a.refusals;
    failures = List.length (List.filter_map said mine); said = List.filter_map said mine; warned = List.concat_map warned mine; landed = List.length (List.filter (fun (l : F.landed) -> l.agent = Some a.name) f.landed);
    redone = redone f a.name; commands = List.length mine; board_writes = List.length rounds; rounds_max = List.fold_left max 0 rounds;
    rounds_mean = (match rounds with [] -> 0. | _ -> float (List.fold_left ( + ) 0 rounds) /. float (List.length rounds)) }

let met (agents : agent list) (f : F.t) (e : Scenario.expectation) =
  let about n test = match List.find_opt (fun (a : agent) -> a.name = n) agents with Some a -> test a | None -> false in
  match e with
  | Landed { agent; commits } -> about agent (fun a -> a.landed >= commits)
  | Trunk_holds { path; text } -> List.assoc_opt path f.on_trunk = Some text
  | Trunk_green -> f.build = F.Green
  | Never_refused n -> about n (fun a -> a.refusals = 0)
  | Refused_at_most { agent; times } -> about agent (fun a -> a.refusals <= times)
  | Blocked_at_most { agent; seconds } -> about agent (fun a -> a.blocked <= seconds)
  | Redone_at_most { agent; commits } -> about agent (fun a -> a.redone <= commits)

(* A scratch file is orphaned when its text is on no trunk and no acting agent holds its card at the end. *)
let orphaned (run : R.t) (f : F.t) =
  let last = match List.rev f.snapshots with s :: _ -> s.cards | [] -> [] in
  let held (c : F.copy) =
    List.exists (fun (h : F.held) -> h.card = c.card && h.status = Card_types.Doing && h.owner = Some c.clone && acting run c.clone run.finish) last
  in
  let on_trunk (c : F.copy) = List.assoc_opt c.path f.on_trunk = Some c.text in
  List.length (List.filter (fun c -> not (held c || on_trunk c)) f.copies)

let escapes (f : F.t) = match f.build with Green -> 0 | Red [] -> 1 | Red ls -> List.length ls

let judge (s : Scenario.t) (run : R.t) (f : F.t) ~blobs ~cpu =
  let agents = List.map (agent run f) run.agents in
  let invariants = invariants s run f blobs in
  let count n = List.length (List.concat_map (fun (i : invariant) -> if i.name = n then i.detail else []) invariants) in
  let last_land = List.fold_left (fun m (a : A.t) -> match a.landed with t :: _ -> Float.max m t | [] -> m) run.start run.agents in
  { id = s.id; title = s.title; clock = s.clock; real_seconds = run.real_seconds; cpu_seconds = cpu; scenario_seconds = run.finish -. run.start; timed_out = run.timed_out;
    agents; escapes = escapes f; first_named = (if escapes f > 0 then Some (f.built_at -. last_land) else None); orphaned = orphaned run f;
    lost = count "no lost work"; stolen = count "no stolen live lease"; invariants;
    expectations = List.map (fun e -> (Scenario.expectation_text e, met agents f e)) s.expects }

let failed t = List.filter_map (fun i -> if i.held then None else Some (i.name ^ ": " ^ match i.detail with d :: _ -> d | [] -> "")) t.invariants

let num x = `Float (Float.round (x *. 10.) /. 10.)
let num_opt = function Some x -> num x | None -> `Null

let agent_json (a : agent) =
  `Assoc [ ("agent", `String a.name); ("to_land_s", num_opt a.to_land); ("blocked_s", num a.blocked);
           ("blocked_on", `Assoc (List.map (fun (k, v) -> (k, num v)) a.blocked_on)); ("idle_s", num a.idle); ("refusals", `Int a.refusals);
           ("failures", `Int a.failures); ("said", `List (List.map (fun l -> `String l) a.said)); ("warned", `List (List.map (fun l -> `String l) a.warned)); ("landed", `Int a.landed); ("redone", `Int a.redone); ("commands", `Int a.commands);
           ("board_writes", `Int a.board_writes); ("board_rounds_max", `Int a.rounds_max); ("board_rounds_mean", num a.rounds_mean) ]

let to_json t =
  `Assoc [ ("scenario", `String t.id); ("title", `String t.title); ("clock", `String (match t.clock with Virtual -> "virtual" | Real -> "real"));
           ("real_s", num t.real_seconds); ("cpu_s", num t.cpu_seconds); ("scenario_s", num t.scenario_seconds); ("timed_out", `Bool t.timed_out);
           ("agents", `List (List.map agent_json t.agents)); ("escapes", `Int t.escapes); ("first_named_s", num_opt t.first_named);
           ("orphaned_files", `Int t.orphaned); ("lost_work", `Int t.lost); ("stolen_live_leases", `Int t.stolen);
           ("invariants", `List (List.map (fun (i : invariant) -> `Assoc [ ("name", `String i.name); ("held", `Bool i.held); ("detail", `List (List.map (fun d -> `String d) i.detail)) ]) t.invariants));
           ("expectations", `List (List.map (fun (e, m) -> `Assoc [ ("expect", `String e); ("met", `Bool m) ]) t.expectations)) ]

let header =
  "| # | scenario | to land (s, max) | blocked (s) | idle (s) | refusals | landed | redone | escapes | orphaned | lost | stolen | board rounds (mean/max) | invariants | target met | real s | cpu s |\n"
  ^ "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"

let row t =
  let sum f = List.fold_left (fun m a -> m +. f a) 0. t.agents and isum f = List.fold_left (fun m a -> m + f a) 0 t.agents in
  let to_land = List.fold_left (fun m a -> match a.to_land with Some x -> Float.max m x | None -> m) 0. t.agents in
  let met = List.length (List.filter snd t.expectations) in
  let unmet = List.filter_map (fun (e, m) -> if m then None else Some e) t.expectations in
  let targets = Printf.sprintf "%d/%d" met (List.length t.expectations) ^ match unmet with [] -> "" | us -> " not met: " ^ String.concat "; " us in
  let writes = isum (fun a -> a.board_writes) and worst = List.fold_left (fun m a -> max m a.rounds_max) 0 t.agents in
  let mean = if writes = 0 then 0. else sum (fun a -> a.rounds_mean *. float a.board_writes) /. float writes in
  Printf.sprintf "| %s | %s | %.0f | %.0f | %.0f | %d | %d | %d | %d | %d | %d | %d | %.1f/%d | %s | %s | %.1f | %.1f |" t.id t.title to_land (sum (fun a -> a.blocked))
    (sum (fun a -> a.idle)) (isum (fun a -> a.refusals)) (isum (fun a -> a.landed)) (isum (fun a -> a.redone)) t.escapes t.orphaned t.lost t.stolen mean worst
    (match failed t with [] -> "hold" | fs -> "FAIL " ^ String.concat "; " fs) targets t.real_seconds t.cpu_seconds
