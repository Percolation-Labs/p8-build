type held = {
  card : string;
  owner : string option;
  status : Card_types.status;
  surface : string list;
  files : string list option;
  contract : string list option;
}
type snapshot = { t : float; cards : held list }
type takeover = { at : float; card : string; held_by : string; by : string }
type recorded = { card : string; agent : string; commit : string; patch : string option }
type landed = { sha : string; card : string option; agent : string option; cut : string option; patch : string option }
type written = { kind : Git.kind; agent : string option; card : string option; path : string option }
type build = Green | Red of string list
type copy = { clone : string; card : string; path : string; text : string }

type t = {
  snapshots : snapshot list;
  takeovers : takeover list;
  recorded : recorded list;
  landed : landed list;
  written : written list;
  build : build;
  built_at : float;
  copies : copy list;
  blobs : string list;
  on_trunk : (string * string) list;
  founded : (string * string) list;
  rounds : (string * int list) list;
  shared : (string * string) list;
}

module W = Scenario_world

let ( let* ) = Result.bind
let lines s = List.filter (( <> ) "") (String.split_on_char '\n' s)
let git (w : W.t) dir args = W.run_in w ~dir ("git" :: args)

let rec all = function
  | [] -> Ok []
  | r :: rest -> let* x = r in let* xs = all rest in Ok (x :: xs)

(* Board commits, oldest first, each with the event it carries and the card files it changed. *)
let board_log (w : W.t) =
  let* out = git w w.origin [ "log"; "--reverse"; "--format=%x1e%H%x1f%b%x1f"; "--name-only"; "p8-board"; "--"; w.project ^ "/cards/" ] in
  let record r =
    match String.split_on_char '\x1f' r with
    | [ sha; body; names ] -> Some (sha, Result.to_option (Git.parse_event (String.trim body)), lines names)
    | _ -> None
  in
  Ok (List.filter_map record (List.filter (fun r -> String.trim r <> "") (String.split_on_char '\x1e' out)))

let card_at (w : W.t) sha path =
  match git w w.origin [ "show"; sha ^ ":" ^ path ] with
  | Error _ -> Ok None
  | Ok text ->
      let* j = Jx.parse text in
      let* c = Card_types.card_of_json j in
      Ok (Some { card = c.id; owner = c.owner; status = c.status; surface = c.surface; files = c.files; contract = c.contract })

let snapshots (w : W.t) =
  let module M = Map.Make (String) in
  let* log = board_log w in
  let step (acc, cards) (sha, ev, names) =
    let* changed = all (List.map (fun p -> Result.map (fun c -> (p, c)) (card_at w sha p)) names) in
    let cards = List.fold_left (fun m (p, c) -> match c with Some c -> M.add p c m | None -> M.remove p m) cards changed in
    let t = match ev with Some (e : Git.event) -> e.t | None -> 0. in
    Ok ({ t; cards = List.map snd (M.bindings cards) } :: acc, cards)
  in
  let* acc, _ = List.fold_left (fun r x -> Result.bind r (fun s -> step s x)) (Ok ([], M.empty)) log in
  Ok (List.rev acc)

let events (w : W.t) = Git.read_events w.origin ~project:w.project

let takeover (e : Git.event) =
  match (e.kind, Jx.str_opt e.json "held_by", Jx.str_opt e.json "by", e.card) with
  | Handed_back, Some held_by, Some by, Some card when held_by <> by -> Some { at = e.t; card; held_by; by }
  | _ -> None

let patch (w : W.t) dir commit =
  match W.run_in w ~dir [ "sh"; "-c"; "git show " ^ Filename.quote commit ^ " | git patch-id --stable" ] with
  | Ok out -> ( match String.split_on_char ' ' (String.trim out) with p :: _ when p <> "" -> Some p | _ -> None)
  | Error _ -> None

let recorded (w : W.t) (e : Git.event) =
  match (e.kind, e.agent, e.card, Jx.str_opt e.json "commit") with
  | Commit, Some agent, Some card, Some commit -> Some { card; agent; commit; patch = patch w (W.clone_of w agent) commit }
  | _ -> None

let trailer name message =
  List.find_map
    (fun l -> if String.starts_with ~prefix:(name ^ ": ") l then Some (String.sub l (String.length name + 2) (String.length l - String.length name - 2)) else None)
    (String.split_on_char '\n' message)

let landed (w : W.t) =
  let* commits = Git.log w.origin (w.founding ^ "..main") in
  Ok (List.map
        (fun (c : Git.commit) ->
          { sha = c.sha; card = trailer "Card" c.message; agent = trailer "Agent" c.message; cut = trailer "Cut" c.message; patch = patch w w.origin c.sha })
        commits)

let written (e : Git.event) = { kind = e.kind; agent = e.agent; card = e.card; path = Jx.str_opt e.json "path" }

let build (w : W.t) =
  let* _ = git w w.trunk [ "fetch"; "-q"; "origin" ] in
  let* _ = git w w.trunk [ "checkout"; "-q"; "--detach"; "origin/main" ] in
  (* The trunk's tests see the run's clock file as every agent's did, so a test that reads it behaves alike. *)
  match W.run_in w ~dir:w.trunk [ "env"; "P8_CLOCK=" ^ w.clock_file; "python3"; "-B"; "-m"; "pytest"; "-q"; "-p"; "no:cacheprovider"; "tests" ] with
  | Ok _ -> Ok Green
  | Error out -> Ok (Red (List.filter (fun l -> String.starts_with ~prefix:"FAILED" l || String.starts_with ~prefix:"ERROR" l) (lines out)))

let scratch_files (w : W.t) (agent, dir) =
  let root = List.fold_left Filename.concat dir [ ".git"; "p8"; "scratch" ] in
  match W.run_in w ~dir [ "find"; root; "-type"; "f"; "-not"; "-name"; "*.json" ] with
  | Error _ -> []
  | Ok out ->
      let rel f = String.sub f (String.length root + 1) (String.length f - String.length root - 1) in
      List.filter_map
        (fun f -> match String.index_opt (rel f) '/' with
           | Some i -> let r = rel f in Some { clone = agent; card = String.sub r 0 i; path = String.sub r (i + 1) (String.length r - i - 1); text = Proc.read_file f }
           | None -> None)
        (lines out)

let blobs (w : W.t) =
  let dirs = w.origin :: List.map snd w.clones in
  let* outs = all (List.map (fun d -> git w d [ "rev-list"; "--objects"; "--all" ]) dirs) in
  Ok (List.sort_uniq compare (List.filter_map (fun l -> match String.split_on_char ' ' l with h :: _ when h <> "" -> Some h | _ -> None) (List.concat_map lines outs)))

let paths (run : Scenario_run.t) = List.sort_uniq compare (List.map (fun (x : Scenario_agent.write) -> x.path) run.writes)

let texts dir paths = List.filter_map (fun p -> let f = Filename.concat dir p in if Sys.file_exists f then Some (p, Proc.read_file f) else None) paths

let shared (w : W.t) run = List.concat_map (fun (_, dir) -> texts dir (paths run)) w.clones

(* The tool keeps one line for each board write in the clone's Git folder: the rounds it took. *)
let rounds_of (agent, dir) =
  let file = List.fold_left Filename.concat dir [ ".git"; "p8"; "board-rounds" ] in
  (agent, if Sys.file_exists file then List.filter_map int_of_string_opt (lines (Proc.read_file file)) else [])

let read (w : W.t) (run : Scenario_run.t) =
  let* snapshots = snapshots w in
  let* evs = events w in
  let* landed = landed w in
  let t0 = Unix.gettimeofday () in
  let* build = build w in
  let built_at = run.finish +. (Unix.gettimeofday () -. t0) in
  let* blobs = blobs w in
  Ok { snapshots; takeovers = List.filter_map takeover evs; recorded = List.filter_map (recorded w) evs; landed; written = List.map written evs; build;
       built_at; copies = List.concat_map (scratch_files w) w.clones; blobs; on_trunk = texts w.trunk (paths run);
       founded = List.filter_map (fun p -> Result.to_option (Result.map (fun t -> (p, t)) (git w w.origin [ "show"; w.founding ^ ":" ^ p ]))) (paths run);
       rounds = List.map rounds_of w.clones; shared = shared w run }

let blob_of (w : W.t) text =
  let file = Filename.temp_file "p8blob" ".txt" in
  Proc.write_file file text;
  let r = W.run_in w ~dir:w.dir [ "git"; "hash-object"; file ] in
  (try Sys.remove file with Sys_error _ -> ());
  Result.map String.trim r
