let ( let* ) = Result.bind

type culprit = { commit : string; subject : string; card : string option; agent : string option }

type trace =
  | Clean
  | No_good
  | Off_trunk
  | Uncommitted
  | Cannot_gate of string
  | Good_already_red of string
  | Found of culprit
  | Unreadable of { commit : string; why : string }
  | Undecided of string list
  | Lost of string

type result = { head : string; good : string option; covered : int option; broke : bool; trace : trace }

(* The code Git bisect reads as "this commit cannot be judged": it is left out of the search instead of counted
   as broken. p8b gate answers it when it cannot start at all. *)
let skip = 125

let after ~prefix l =
  let n = String.length prefix in
  if String.length l > n && String.sub l 0 n = prefix then Some (String.trim (String.sub l n (String.length l - n))) else None

let trailers message =
  let lines = String.split_on_char '\n' message in
  let last prefix = List.fold_left (fun acc l -> match after ~prefix l with Some v -> Some v | None -> acc) None lines in
  (last "Card: ", last "Agent: ")

(* Git bisect run ends with 0 only when it found the first bad commit, and then refs/bisect/bad holds it. While
   the search is undecided the code is not 0 and the ref still points at the earliest commit known to be bad. The
   words of the report are never read: Git 2.56 changed them, and they go to another stream on another version. *)
let bad_commit dir (ran : (Proc.output, Proc.failure) Stdlib.result) =
  match ran with Ok _ -> Git.resolve dir "refs/bisect/bad" | Error _ -> Ok None

let short s = if String.length s > 8 then String.sub s 0 8 else s
let shorts l = String.concat " " (List.map short l)
let counted l = if List.length l = 1 then "1 commit" else Printf.sprintf "%d commits" (List.length l)

let skipped_commits log = List.filter_map (after ~prefix:"git bisect skip ") (String.split_on_char '\n' log)

(* A trace that proved nothing says why, and then says plainly that it names nobody. An untested commit is not an
   innocent one, and a good mark that is already red makes every verdict measured against it meaningless. *)
let nobody merges why = merges ^ ", broken. " ^ why ^ ", and this names no commit, no card and no agent"

let merges_since r = match r.covered with Some n -> Printf.sprintf "%d merges since p8-good" n | None -> "merges not counted"

let summary r =
  let merges = merges_since r in
  match r.trace with
  | Clean -> merges ^ ", clean"
  | No_good -> if r.broke then "broken. No p8-good branch yet, so no trace" else "clean. No p8-good branch yet"
  | Off_trunk -> "broken. p8-good is not on this trunk, so no trace"
  | Uncommitted -> merges ^ ". The gates pass on a clean checkout, so the break is in files not committed"
  | Unreadable { commit; why } ->
      Printf.sprintf "%s, broken by %s, which Git here cannot read, so no subject, no card and no agent: %s" merges (short commit) why
  | Cannot_gate why | Good_already_red why -> nobody merges why
  | Undecided left ->
      nobody merges
        (Printf.sprintf "%s between p8-good and the head could not be gated, so the break could be in any of them (%s)"
           (counted left) (shorts left))
  | Lost why -> nobody merges ("bisect named no commit: " ^ why)
  | Found c ->
      Printf.sprintf "%s, broken by %s %s. Card: %s. Agent: %s" merges (short c.commit) c.subject
        (Option.value c.card ~default:"none, the design stage") (Option.value c.agent ~default:"none")

let opt_str = function Some s -> `String s | None -> `Null

let word_of = function
  | Clean -> "clean"
  | No_good -> "no_good"
  | Off_trunk -> "off_trunk"
  | Uncommitted -> "uncommitted"
  | Cannot_gate _ -> "cannot_gate"
  | Good_already_red _ -> "good_already_red"
  | Found _ -> "found"
  | Unreadable _ -> "unreadable"
  | Undecided _ -> "undecided"
  | Lost _ -> "lost"

let to_json ~project ~t r =
  let word = word_of r.trace in
  let c = match r.trace with Found c -> Some c | _ -> None in
  let traced = match r.trace with Found c -> Some c.commit | Unreadable u -> Some u.commit | _ -> None in
  let left = match r.trace with Undecided l -> l | _ -> [] in
  let of_c f = opt_str (Option.bind c f) in
  `Assoc
    [ ("kind", `String "build"); ("project", `String project); ("t", `Float t); ("commit", `String r.head); ("good", opt_str r.good);
      ("covered", match r.covered with Some n -> `Int n | None -> `Null); ("broke", `Bool r.broke); ("trace", `String word);
      ("first_bad", opt_str traced); ("subject", of_c (fun c -> Some c.subject)); ("card", of_c (fun c -> c.card));
      ("agent", of_c (fun c -> c.agent)); ("skipped", `List (List.map (fun s -> `String s) left)) ]

(* A log that failed has no subject and no trailers to read, and reporting them as empty would name a commit and blame
   the design stage for it. *)
let culprit dir sha =
  let* message = Git.read dir [ "log"; "-1"; "--format=%B"; sha ] in
  let card, agent = trailers message in
  Ok { commit = sha; subject = List.hd (String.split_on_char '\n' message); card; agent }

(* The gate is read by its status alone, so this is the one place that turns an ending back into a number, in the
   words bisect reads: 128 and the signal for a signal, and skip for a program that was never started, because a gate
   that never ran has judged nothing and may name no commit. [TRK-3] *)
let gate_at command =
  match Proc.run (List.hd command) (List.tl command) with
  | Ok _ -> 0
  | Error { Proc.ending = Proc.Exited code; _ } -> code
  | Error { Proc.ending = Proc.Signalled signal; _ } -> 128 + signal
  | Error { Proc.ending = Proc.Not_started _; _ } -> skip

let last_line s = match List.rev (String.split_on_char '\n' (String.trim s)) with l :: _ -> l | [] -> "no output"

(* The two ends the search rests on, each gated before a single step is taken. The head must fail, or there is
   nothing to find; the commit marked good must pass, or every verdict after it is measured against a red mark.
   None carries on, Some is a trace that names nobody. The gate judges whatever is checked out, so a checkout that
   failed is an error and never a verdict on the commit marked good. *)
let ends work command ~good =
  match gate_at command with
  | 0 -> Ok (Some Uncommitted)
  | c when c = skip -> Ok (Some (Cannot_gate "the gate cannot run on a clean checkout of the head, so no commit here can be gated"))
  | _ -> (
      let* _ = Git.read work [ "checkout"; "-q"; "--detach"; good ] in
      let red why = Ok (Some (Good_already_red (Printf.sprintf why (short good)))) in
      match gate_at command with
      | 0 -> Ok None
      | c when c = skip -> red "the gate cannot run at %s, the commit marked good"
      | _ -> red "the gate already fails at %s, the commit marked good, so the break is at or before it")

(* A trace that names nobody can only repeat what Git said, so what the bisect printed is read here whichever way it
   ended. The words are the whole of the help, and no commit, card or agent is ever named from them. *)
let said_by (ran : (Proc.output, Proc.failure) Stdlib.result) =
  let printed = match ran with Ok printed -> printed | Error (f : Proc.failure) -> f.printed in
  printed.Proc.out ^ "\n" ^ printed.Proc.err

(* Bisect between the two ends and report only what it proved. [TRK-1] *)
let search (p : Project.t) work command ~head ~good =
  let* _ = Git.read work [ "bisect"; "start"; head; good ] in
  let ran = Git.git work ([ "bisect"; "run" ] @ command) in
  let* bad = bad_commit work ran in
  match bad with
  | Some sha -> Ok (match culprit p.repo sha with Ok c -> Found c | Error why -> Unreadable { commit = sha; why })
  | None ->
      let* log = Git.read work [ "bisect"; "log" ] in
      Ok (match skipped_commits log with [] -> Lost (last_line (said_by ran)) | left -> Undecided left)

(* Bisect in a spare worktree, so no file of the shared directory is touched. *)
let bisect (p : Project.t) ~head ~good ~gate =
  let work = Filename.temp_file "p8-trace-" "" in
  Sys.remove work;
  match Git.git p.repo [ "worktree"; "add"; "-q"; "--detach"; work; head ] with
  | Error f -> Ok (Lost ("could not make a worktree: " ^ Proc.failure_line f))
  | Ok _ ->
      let inside = if p.root = p.repo then work else Filename.concat work (String.sub p.root (String.length p.repo + 1) (String.length p.root - String.length p.repo - 1)) in
      let command = gate inside in
      let finish () =
        ignore (Git.git work [ "bisect"; "reset" ]);
        ignore (Git.git p.repo [ "worktree"; "remove"; "--force"; work ])
      in
      Fun.protect ~finally:finish (fun () ->
          let* ended = ends work command ~good in
          match ended with Some t -> Ok t | None -> search p work command ~head ~good)

let traced p ~head ~good ~ready ~gate =
  match ready () with Some why -> Ok (Cannot_gate why) | None -> bisect p ~head ~good ~gate

let same_folder a b = try Unix.realpath a = Unix.realpath b with Unix.Unix_error _ -> a = b

(* Each project of a repository keeps its own last clean trunk, so one project's clean build never moves the base
   another project's broken build is traced from. The project at the top of the repository keeps the plain name. *)
let good_ref (p : Project.t) = if same_folder p.root p.repo then "p8-good" else "p8-good-" ^ p.schematic.name

let find (p : Project.t) ~broke ~ready ~gate =
  let* tip = Git.resolve p.repo "HEAD" in
  let* good = Git.tip p.repo (good_ref p) in
  let plain trace = Ok { head = Option.value tip ~default:""; good; covered = None; broke; trace } in
  let off () = plain (if broke then Off_trunk else Clean) in
  match (tip, good) with
  | _, None -> plain No_good
  | None, Some _ -> off ()
  | Some head, Some g ->
      let* on_trunk = Git.is_ancestor p.repo ~of_:head g in
      if not on_trunk then off ()
      else
        let* count = Git.read p.repo [ "rev-list"; "--count"; g ^ ".." ^ head ] in
        let* trace = if broke then traced p ~head ~good:g ~ready ~gate else Ok Clean in
        Ok { head; good; covered = int_of_string_opt (String.trim count); broke; trace }

let plumb dir ?stdin args =
  match Proc.run ?stdin "git" ([ "-C"; dir; "-c"; "user.name=p8"; "-c"; "user.email=p8@p8.local" ] @ args) with
  | Ok printed -> Ok (String.trim printed.Proc.out)
  | Error (f : Proc.failure) -> Error (String.trim f.printed.Proc.err)

let mark (p : Project.t) event =
  let commit = Jx.str event "commit" and broke = Jx.bool ~default:true event "broke" in
  let* head = Git.resolve p.repo "HEAD" in
  let* () = if head = Some commit then Ok () else Error "the last build here was of another commit. Run p8b build first." in
  let* parent = Git.tip p.repo "p8-builds" in
  let* tree = plumb p.repo ~stdin:"" [ "mktree" ] in
  let verdict = if broke then "broke" else "clean" in
  let subject = Printf.sprintf "%s: trunk build of %s, %s" p.schematic.name (short commit) verdict in
  let message = subject ^ "\n\n" ^ Jx.to_line event ^ "\n" in
  let* made = plumb p.repo ([ "commit-tree"; tree; "-m"; message ] @ match parent with Some x -> [ "-p"; x ] | None -> []) in
  let* _ = plumb p.repo [ "update-ref"; "refs/heads/p8-builds"; made ] in
  let* _ = if broke then Ok "" else plumb p.repo [ "update-ref"; "refs/heads/" ^ good_ref p; commit ] in
  Ok (subject ^ (if broke then ". " ^ good_ref p ^ " stays where it was" else ". " ^ good_ref p ^ " moved to " ^ short commit))

(* The command bisect runs at each step: this same executable, gating stages only, on the checkout it is given.
   git bisect run hands its own GIT_DIR and GIT_PREFIX to that command, and a gate that inherits them asks Git
   about the repository bisect is driving instead of the checkout it was given, so it judges no file and passes
   over a break. The step is run with that environment cleared. *)
let gate_command (c : Registry.context) dir =
  let exe = try Unix.realpath Sys.executable_name with Unix.Unix_error _ -> Sys.executable_name in
  [ "env"; "-u"; "GIT_DIR"; "-u"; "GIT_WORK_TREE"; "-u"; "GIT_INDEX_FILE"; "-u"; "GIT_PREFIX"; exe; "gate"; "--project"; dir ]
  @ match c.option "pack" with Some n -> [ "--pack"; n ] | None -> []

(* Whether the gate can run here at all, asked once and before any worktree exists: every gating stage reaches the
   language through a pack, so a machine with no pack for this project gates no commit and may blame none. [PHIL-22] *)
let gate_ready (c : Registry.context) () =
  match Stages.pack c with Ok _ -> None | Error e -> Some ("the gate cannot run here at all: " ^ e)

(* The board's objects are written by the core with no start of Git, so every trunk build checks them, and a bad one
   fails the stage by name, as a trunk Git could not read does, and then both are said. A board that is not here
   passes and says nothing was checked. [TRK-7] *)
let verdict ~unread said (v : Trunk_objects.verdict) =
  let line = said ^ ". " ^ Trunk_objects.summary v in
  match v with
  | Corrupt bad -> Stage.fail ~detail:(List.map (fun (f : Trunk_objects.finding) -> f.object_ ^ ": " ^ f.said) bad) line
  | Unchecked _ -> Stage.fail line
  | Sound _ | No_board -> if unread then Stage.fail line else Stage.pass line

let path ~git_dir ~project = List.fold_left Filename.concat git_dir [ "p8"; "facts"; project ^ ".trunk.json" ]

let stage (c : Registry.context) earlier =
  let p = c.project in
  let gates = List.filter (fun (r : Stage.report) -> r.stage.gates) earlier in
  let gates = if gates = [] then List.map Stage.run (Stages.gates c) else gates in
  let found = find p ~broke:(Stage.gate_failed gates <> []) ~ready:(gate_ready c) ~gate:(gate_command c) in
  let keep r =
    Stages.keep
      (path ~git_dir:p.git_dir ~project:p.schematic.name)
      (to_json ~project:p.schematic.name ~t:(Unix.gettimeofday ()) r)
  in
  Result.iter keep found;
  let unread, said =
    match found with
    | Ok ({ trace = Unreadable _; _ } as r) -> (true, summary r)
    | Ok r -> (false, summary r)
    | Error why -> (true, "the trunk could not be read: " ^ why)
  in
  verdict ~unread said (Trunk_objects.check p.repo)

let () =
  Registry.register
    { name = "trunk"; after = [ "check"; "test" ];
      summary = "count the merges since the last clean trunk (p8-good) and, if a gate fails, trace the break with bisect";
      options = [ Stages.pack_option ]; flags = []; opt_in = false; raw = None;
      make = (fun c -> { Stage.name = "trunk"; gates = false; run = stage c }) }
