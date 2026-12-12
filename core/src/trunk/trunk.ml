type culprit = { commit : string; subject : string; card : string option; agent : string option }
type trace = Clean | No_good | Off_trunk | Uncommitted | Found of culprit | Unreadable of string | Lost of string
type result = { head : string; good : string option; covered : int option; broke : bool; trace : trace }

let after ~prefix l =
  let n = String.length prefix in
  if String.length l > n && String.sub l 0 n = prefix then Some (String.trim (String.sub l n (String.length l - n))) else None

let trailers message =
  let lines = String.split_on_char '\n' message in
  let last prefix = List.fold_left (fun acc l -> match after ~prefix l with Some v -> Some v | None -> acc) None lines in
  (last "Card: ", last "Agent: ")

let first_bad output =
  let marker = " is the first bad commit" in
  List.find_map
    (fun l ->
      let n = String.length l and m = String.length marker in
      if n > m && String.sub l (n - m) m = marker then Some (String.sub l 0 (n - m)) else None)
    (String.split_on_char '\n' output)

(* Bisect leaves its answer in a ref, refs/bisect/bad, which is data. Its report is prose, and which stream that
   prose goes to is up to the version: Git 2.43 on Linux writes it to standard output and 2.56.1 on macOS to
   standard error. The ref is asked first and the words are read only if the ref is not there. *)
let bad_commit dir (ran : Proc.result) =
  match Git.resolve dir "refs/bisect/bad" with Some sha -> Some sha | None -> first_bad (ran.out ^ "\n" ^ ran.err)

let short s = if String.length s > 8 then String.sub s 0 8 else s

let summary r =
  let merges = match r.covered with Some n -> Printf.sprintf "%d merges since p8-good" n | None -> "merges not counted" in
  match r.trace with
  | Clean -> merges ^ ", clean"
  | No_good -> if r.broke then "broken. No p8-good branch yet, so no trace" else "clean. No p8-good branch yet"
  | Off_trunk -> "broken. p8-good is not on this trunk, so no trace"
  | Uncommitted -> merges ^ ". The gates pass on a clean checkout, so the break is in files not committed"
  | Unreadable sha -> Printf.sprintf "%s, broken by %s, which Git here cannot read, so no subject, no card and no agent" merges (short sha)
  | Lost why -> merges ^ ", broken. Bisect named no commit: " ^ why
  | Found c ->
      Printf.sprintf "%s, broken by %s %s. Card: %s. Agent: %s" merges (short c.commit) c.subject
        (Option.value c.card ~default:"none, the design stage") (Option.value c.agent ~default:"none")

let opt_str = function Some s -> `String s | None -> `Null

let word_of = function
  | Clean -> "clean"
  | No_good -> "no_good"
  | Off_trunk -> "off_trunk"
  | Uncommitted -> "uncommitted"
  | Found _ -> "found"
  | Unreadable _ -> "unreadable"
  | Lost _ -> "lost"

let to_json ~project ~t r =
  let word = word_of r.trace in
  let c = match r.trace with Found c -> Some c | _ -> None in
  let traced = match r.trace with Found c -> Some c.commit | Unreadable sha -> Some sha | _ -> None in
  let of_c f = opt_str (Option.bind c f) in
  `Assoc
    [ ("kind", `String "build"); ("project", `String project); ("t", `Float t); ("commit", `String r.head); ("good", opt_str r.good);
      ("covered", match r.covered with Some n -> `Int n | None -> `Null); ("broke", `Bool r.broke); ("trace", `String word);
      ("first_bad", opt_str traced); ("subject", of_c (fun c -> Some c.subject)); ("card", of_c (fun c -> c.card));
      ("agent", of_c (fun c -> c.agent)) ]

(* The subject and the trailers are only worth as much as the message Git handed back, so the exit code is read
   before the words. A log that failed has no subject and no trailers to read, and reporting them as empty would
   name a commit and blame the design stage for it. *)
let culprit dir sha =
  let r = Git.git dir [ "log"; "-1"; "--format=%B"; sha ] in
  if r.code <> 0 then None
  else
    let card, agent = trailers r.out in
    Some { commit = sha; subject = List.hd (String.split_on_char '\n' r.out); card; agent }

(* Bisect in a spare worktree, so no file of the shared directory is touched. *)
let bisect (p : Project.t) ~good ~gate =
  let work = Filename.temp_file "p8-trace-" "" in
  Sys.remove work;
  let added = Git.git p.repo [ "worktree"; "add"; "-q"; "--detach"; work; "HEAD" ] in
  if added.code <> 0 then Lost ("could not make a worktree: " ^ String.trim added.err)
  else
    let inside = if p.root = p.repo then work else Filename.concat work (String.sub p.root (String.length p.repo + 1) (String.length p.root - String.length p.repo - 1)) in
    let command = gate inside in
    let finish () =
      ignore (Git.git work [ "bisect"; "reset" ]);
      ignore (Git.git p.repo [ "worktree"; "remove"; "--force"; work ])
    in
    Fun.protect ~finally:finish (fun () ->
        if (Proc.run (List.hd command) (List.tl command)).code = 0 then Uncommitted
        else begin
          ignore (Git.git work [ "bisect"; "start"; "HEAD"; good ]);
          let ran = Git.git work ([ "bisect"; "run" ] @ command) in
          match bad_commit work ran with
          | Some sha -> ( match culprit p.repo sha with Some c -> Found c | None -> Unreadable sha)
          | None -> Lost (match List.rev (String.split_on_char '\n' (String.trim (ran.out ^ ran.err))) with l :: _ -> l | [] -> "no output")
        end)

let find (p : Project.t) ~broke ~gate =
  let head = Option.value (Git.resolve p.repo "HEAD") ~default:"" in
  let good = Option.bind (Git.find_ref p.repo "p8-good") (Git.resolve p.repo) in
  match good with
  | None -> { head; good; covered = None; broke; trace = No_good }
  | Some g when (Git.git p.repo [ "merge-base"; "--is-ancestor"; g; "HEAD" ]).code <> 0 ->
      { head; good; covered = None; broke; trace = (if broke then Off_trunk else Clean) }
  | Some g ->
      let covered = int_of_string_opt (String.trim (Git.git p.repo [ "rev-list"; "--count"; g ^ "..HEAD" ]).out) in
      { head; good; covered; broke; trace = (if broke then bisect p ~good:g ~gate else Clean) }

let ( let* ) = Result.bind

let plumb dir ?stdin args =
  let r = Proc.run ?stdin "git" ([ "-C"; dir; "-c"; "user.name=p8"; "-c"; "user.email=p8@p8.local" ] @ args) in
  if r.code = 0 then Ok (String.trim r.out) else Error (String.trim r.err)

let mark (p : Project.t) event =
  let commit = Jx.str event "commit" and broke = Jx.bool ~default:true event "broke" in
  let* () = if Git.resolve p.repo "HEAD" = Some commit then Ok () else Error "the last build here was of another commit. Run p8b build first." in
  let parent = Option.bind (Git.find_ref p.repo "p8-builds") (Git.resolve p.repo) in
  let* tree = plumb p.repo ~stdin:"" [ "mktree" ] in
  let verdict = if broke then "broke" else "clean" in
  let subject = Printf.sprintf "%s: trunk build of %s, %s" p.schematic.name (short commit) verdict in
  let message = subject ^ "\n\n" ^ Jx.to_line event ^ "\n" in
  let* made = plumb p.repo ([ "commit-tree"; tree; "-m"; message ] @ match parent with Some x -> [ "-p"; x ] | None -> []) in
  let* _ = plumb p.repo [ "update-ref"; "refs/heads/p8-builds"; made ] in
  let* _ = if broke then Ok "" else plumb p.repo [ "update-ref"; "refs/heads/p8-good"; commit ] in
  Ok (subject ^ (if broke then ". p8-good stays where it was" else ". p8-good moved to " ^ short commit))

(* The command bisect runs at each step: this same executable, gating stages only, on the checkout it is given. *)
let gate_command (c : Registry.context) dir =
  let exe = try Unix.realpath Sys.executable_name with Unix.Unix_error _ -> Sys.executable_name in
  [ exe; "gate"; "--project"; dir ] @ match c.option "pack" with Some n -> [ "--pack"; n ] | None -> []

let stage (c : Registry.context) earlier =
  let p = c.project in
  let gates = List.filter (fun (r : Stage.report) -> r.stage.gates) earlier in
  let gates = if gates = [] then List.map Stage.run (Stages.gates c) else gates in
  let r = find p ~broke:(Stage.gate_failed gates <> []) ~gate:(gate_command c) in
  Stages.keep
    (Db.trunk_path ~git_dir:p.git_dir ~project:p.schematic.name)
    (to_json ~project:p.schematic.name ~t:(Unix.gettimeofday ()) r);
  Stage.pass (summary r)

let () =
  Registry.register
    { name = "trunk"; after = [ "check"; "test" ];
      summary = "count the merges since the last clean trunk (p8-good) and, if a gate fails, trace the break with bisect";
      options = [ Stages.pack_option ]; flags = []; opt_in = false; raw = None;
      make = (fun c -> { Stage.name = "trunk"; gates = false; run = stage c }) }
