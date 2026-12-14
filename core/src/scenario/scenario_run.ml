module Agent = Scenario_agent
module Verdict = Scenario_verdict
module Spawn = Scenario_spawn
module M = Map.Make (String)

type entry = { agent : string; line : int; verb : Scenario.verb; started : float; ended : float; outcome : Verdict.outcome; output : string }

type t = {
  agents : Agent.t list;
  entries : entry list;
  writes : Agent.write list;
  start : float;
  finish : float;
  real_seconds : float;
  timed_out : bool;
}

type running = { proc : Spawn.t; step : Scenario.step; since : float; kill_at : float option }

(* An agent refused what it asked for, waiting to be woken when it frees (ADR M9): its card and the files. *)
type sleeper = { card : string; things : string list }

type state = {
  w : Scenario_world.t;
  s : Scenario.t;
  start : float;
  offset : float;  (** virtual minus real seconds *)
  agents : Agent.t M.t;
  running : running M.t;
  log : entry list;  (** newest first *)
  writes : Agent.write list;  (** newest first *)
  asleep : sleeper M.t;  (** by agent *)
}

let retry_default = 30.
let now st = Unix.gettimeofday () +. st.offset
let tick st = Proc.write_file st.w.clock_file (Printf.sprintf "%.3f\n" (now st))

let virtual_now (w : Scenario_world.t) =
  match Clock.parse (Proc.read_file w.clock_file) with Ok t -> t | Error _ -> Unix.gettimeofday ()

let note st (a : Agent.t) step ~since outcome output =
  let e = { agent = a.name; line = step.Scenario.line; verb = step.verb; started = since; ended = now st; outcome; output } in
  { st with log = e :: st.log }

let put_agent st (a : Agent.t) = { st with agents = M.add a.name a st.agents }
let next st (a : Agent.t) = Agent.advance (Agent.end_wait a ~now:(now st)) ~start:st.start ~now:(now st)

(* The agent writes the whole text into its scratch copy, stamped with the virtual now. *)
let write st (a : Agent.t) ~card ~path ~text =
  let file = Agent.scratch a ~card ~path in
  Proc.mkdir_p (Filename.dirname file);
  Proc.write_file file text;
  (try Unix.utimes file (now st) (now st) with Unix.Unix_error _ -> ());
  let w = { Agent.by = a.name; card; path; text; at = now st } in
  ({ a with opened = if List.mem (card, path) a.opened then a.opened else (card, path) :: a.opened }, { st with writes = w :: st.writes })

(* The text after one line equal to [after], or at the end when no line is. *)
let inserted ~existing ~after ~text =
  let lines = String.split_on_char '\n' existing in
  let rec go = function
    | [] -> [ String.trim text ]
    | l :: rest when String.trim l = after -> l :: String.trim text :: rest
    | l :: rest -> l :: go rest
  in
  String.concat "\n" (go lines)

(* An insert adds its text to what the agent's own copy holds now. *)
let insert st (a : Agent.t) ~card ~path ~after ~text =
  let file = Agent.scratch a ~card ~path in
  let existing = if Sys.file_exists file then Proc.read_file file else "" in
  write st a ~card ~path ~text:(inserted ~existing ~after ~text)

(* A step that needs no process takes effect at once. *)
let at_once st (a : Agent.t) (step : Scenario.step) =
  let a, st =
    match step.verb with
    | Write { card; path; text } -> write st a ~card ~path ~text
    | Insert { card; path; after; text } -> insert st a ~card ~path ~after ~text
    | Stop -> ({ a with gone = true }, st)
    | Offline -> ({ a with offline = true }, st)
    | Online -> ({ a with offline = false }, st)
    | Cut _ | Claim _ | Extend _ | Put _ | Commit _ | Done _ | Land | Follow | Sync | Step _ | Flash _ | Hand_back _ | Need _ | Kill _ | Rebase_trunk -> (a, st)
  in
  let st = note st a step ~since:(now st) Verdict.Ok_ "" in
  put_agent st (next st a)

let kill_at st (step : Scenario.step) =
  match step.verb with
  | Kill { after_ms; _ } -> Some (Unix.gettimeofday () +. (float after_ms /. 1000.))
  | Cut _ | Claim _ | Extend _ | Write _ | Insert _ | Put _ | Commit _ | Done _ | Land | Follow | Sync | Step _ | Flash _ | Hand_back _ | Need _
  | Stop | Offline | Online | Rebase_trunk -> ignore st; None

let launch st (a : Agent.t) step dir argv =
  let env = Scenario_world.env st.w st.s.clock ~offline:a.offline in
  match Spawn.start ~dir ~env argv with
  | Ok proc -> { st with running = M.add a.name { proc; step; since = now st; kill_at = kill_at st step } st.running }
  | Error e -> put_agent (note st a step ~since:(now st) (Verdict.Failed e) e) (next st a)

let begin_step st (a : Agent.t) step =
  let a = { a with first = (match a.first with Some t -> Some t | None -> Some (now st)) } in
  let st = put_agent { st with asleep = M.remove a.name st.asleep } a in
  match Agent.command ~p8:st.w.tool.p8 ~scenario:st.s.id ~founding:st.w.founding a step with
  | Nothing -> at_once st a step
  | Run argv -> launch st a step a.dir argv
  | Run_in_trunk argv -> launch st a step st.w.trunk argv

let ready st (a : Agent.t) = (not a.gone) && a.pending <> [] && a.due <= now st && not (M.mem a.name st.running)

let start_ready st =
  M.fold (fun _ (a : Agent.t) st -> if ready st a then begin_step st a (List.hd a.pending) else st) st.agents st

let retry st (a : Agent.t) ~in_ = { a with due = now st +. in_ }

(* What a refused step waits for: the file an open for a write asked for, or the files its agent has open on the
   card it put; none for any other step. *)
let sleeper_of (a : Agent.t) (step : Scenario.step) =
  match step.verb with
  | Write { card; path; _ } | Insert { card; path; _ } -> Some { card; things = [ path ] }
  | Put card | Kill { during = During_put; card; _ } -> (
      match List.filter_map (fun (c, p) -> if c = card then Some p else None) a.opened with [] -> None | things -> Some { card; things })
  | Cut _ | Claim _ | Extend _ | Commit _ | Done _ | Land | Follow | Sync | Step _ | Flash _ | Hand_back _ | Need _
  | Stop | Offline | Online | Rebase_trunk | Kill { during = During_commit; _ } -> None

(* One look by the tool, p8 wait --look, at whether what a sleeper waits for is free for it now and its turn. *)
let free_for st (a : Agent.t) (z : sleeper) =
  let argv = st.w.tool.p8 @ [ "wait"; z.card ] @ z.things @ [ "--agent"; a.name; "--look" ] in
  match Spawn.run ~dir:a.dir ~env:(Scenario_world.env st.w st.s.clock ~offline:a.offline) argv with
  | Ok { code = Exited 0; _ } -> true
  | Ok _ | Error _ -> false

(* After a step that may have freed something, each sleeper that the tool finds free is woken at once. *)
let wake st =
  M.fold
    (fun name z st ->
      let a = M.find name st.agents in
      if free_for st a z then put_agent { st with asleep = M.remove name st.asleep } (retry st a ~in_:0.) else st)
    st.asleep st

let sleep st (a : Agent.t) step = match sleeper_of a step with Some z -> { st with asleep = M.add a.name z st.asleep } | None -> st

(* What an ended command means for its agent. *)
let settle st (a : Agent.t) (r : running) (ended : Spawn.ended) =
  let outcome = Verdict.judge r.step.verb ended in
  let st = note st a r.step ~since:r.since outcome ended.output in
  let t = now st in
  match (outcome, r.step.verb) with
  | Ok_, Write { card; path; text } -> let a, st = write st a ~card ~path ~text in put_agent st (next st a)
  | Ok_, Insert { card; path; after; text } -> let a, st = insert st a ~card ~path ~after ~text in put_agent st (next st a)
  | Ok_, Land -> wake (put_agent st (next st { a with landed = t :: a.landed }))
  | Ok_, _ -> wake (put_agent st (next st a))
  | Failed _, _ -> put_agent st (next st a)
  | Refused { holder; retry_in }, _ ->
      let on = Option.value holder ~default:"someone" and wait = Option.value retry_in ~default:retry_default in
      let a = Agent.begin_wait { a with refusals = a.refusals + 1 } Blocked ~on ~now:t in
      sleep (put_agent st (retry st a ~in_:(Float.max 1. wait))) a r.step
  | Trunk_moved, _ -> put_agent st (retry st (Agent.begin_wait a Idle ~on:"origin's main moved" ~now:t) ~in_:0.)
  | Killed, _ -> put_agent st { (Agent.end_wait a ~now:t) with gone = true; pending = [] }

let collect st =
  M.fold
    (fun name r st ->
      (match r.kill_at with Some k when Unix.gettimeofday () >= k -> Spawn.kill r.proc | Some _ | None -> ());
      match Spawn.poll r.proc with
      | None -> st
      | Some ended -> settle { st with running = M.remove name st.running } (M.find name st.agents) r ended)
    st.running st

let soonest st =
  M.fold (fun _ (a : Agent.t) acc -> if a.gone || a.pending = [] then acc else Some (Float.min a.due (Option.value acc ~default:a.due))) st.agents None

(* Nothing runs and nothing may start yet: a virtual clock jumps to the next step, a real one waits for it. *)
let pass_time st due =
  match st.s.clock with
  | Scenario.Virtual -> { st with offset = st.offset +. (due -. now st) }
  | Real -> Unix.sleepf (Float.min 0.5 (Float.max 0.01 (due -. now st))); st

let rec loop st ~until ~real_end =
  tick st;
  let st = start_ready (collect st) in
  let busy = not (M.is_empty st.running) in
  match soonest st with
  | None when not busy -> (st, false)
  | _ when now st > until || Unix.gettimeofday () > real_end -> (st, true)
  | Some due when (not busy) && due > now st -> loop (pass_time st due) ~until ~real_end
  | Some _ | None -> Unix.sleepf 0.02; loop st ~until ~real_end

let stop_all st = M.iter (fun _ r -> Spawn.kill r.proc; ignore (Spawn.poll r.proc)) st.running

let run w (s : Scenario.t) ~limit =
  let real0 = Unix.gettimeofday () in
  let start = virtual_now w in
  let offset = start -. real0 in
  let agent name = Agent.make ~name ~dir:(Scenario_world.clone_of w name) ~start (List.filter (fun st -> st.Scenario.agent = name) s.steps) in
  let names = Scenario.agents s in
  let agents = List.fold_left (fun m n -> M.add n (agent n) m) M.empty names in
  let last = List.fold_left (fun m (st : Scenario.step) -> Float.max m st.at) 0. s.steps in
  let st0 = { w; s; start; offset; agents; running = M.empty; log = []; writes = []; asleep = M.empty } in
  let st, timed_out = loop st0 ~until:(start +. last +. 7200.) ~real_end:(real0 +. limit) in
  stop_all st;
  let closed n = Agent.end_wait (M.find n st.agents) ~now:(now st) in
  { agents = List.map closed names; entries = List.rev st.log; writes = List.rev st.writes; start; finish = now st;
    real_seconds = Unix.gettimeofday () -. real0; timed_out }
