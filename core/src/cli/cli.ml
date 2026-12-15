type command = { name : string; project : string; options : (string * string) list; flags : string list }

let project_option = ("project", "run against the project at or above DIR (default: the current folder)")

(* What p8b watch reads. It is not a stage: it never ends by itself, so no build could run it. *)
let watch_options =
  [ ("for", ("NAMES", "watch: who listens, then the other names it answers to, after commas"));
    ("every", ("SECONDS", "watch: the time between two looks (default: 20)")) ]
(* What a long command reads to beat while it runs (ADR M6), so the agent that started it stays heard on its card. *)
let beat_options =
  [ ("agent", ("NAME", "build, gate and the stages: the agent that runs it, which beats on --card every 45 s while it runs"));
    ("card", ("ID", "build, gate and the stages: the card the agent's beat renews")) ]

let watch_flags = [ ("once", "watch: end after the first messages, which wakes an agent that waits for a command") ]

(* What every stage declares, each name once, in build order. *)
let declared pick (entries : Registry.entry list) =
  List.fold_left (fun acc d -> if List.mem_assoc (fst d) acc then acc else acc @ [ d ]) [] (List.concat_map pick entries)

let options entries = declared (fun (e : Registry.entry) -> List.map (fun (n, value, help) -> (n, (value, help))) e.options) entries

(* An opt-in stage has a flag of its own name. The entry says so, and the flag is made here from that. *)
let flags entries =
  let own (e : Registry.entry) = if e.opt_in then [ (e.name, "build: include the " ^ e.name ^ " stage, which is skipped otherwise") ] else [] in
  declared (fun e -> own e @ e.flags) entries

let skips (e : Registry.entry) (c : command) = e.opt_in && not (List.mem e.name c.flags)
let raw (e : Registry.entry) (c : command) = match e.raw with Some f -> List.mem f c.flags | None -> false
let names (entries : Registry.entry list) = List.map (fun (e : Registry.entry) -> e.name) entries

let usage entries =
  let command (name, help) = Printf.sprintf "  %-8s %s" name help in
  let option (name, value, help) = Printf.sprintf "  %-17s %s" (String.trim ("--" ^ name ^ " " ^ value)) help in
  String.concat "\n"
    ([ "p8b: the P8 Build master builder"; ""; "usage: p8b <command> [options]"; ""; "commands:";
       command ("build", "run every stage in order: " ^ String.concat ", " (names entries)) ]
    @ List.map (fun (e : Registry.entry) -> command (e.name, e.summary)) entries
    @ [ command ("gate", "run only the gating stages. Exit 0 pass, 1 fail, 125 could not start. Bisect runs this");
        command ("mark", "record the last build here in Git: one commit on p8-builds, and p8-good moves if it was clean");
        command ("watch", "wait for messages on the board to the names given by --for, print each, and leave a receipt") ]
    @ List.map command Asking.usage
    @ [ command ("pr", "pr <name> --title \"ADR: ...\" --body FILE: deliver the newest verified commit on main as the branch pr/<name>, its message carrying the decision");
        command ("follow", "follow [--agent A] [--tool DIR]: bring the workspace in step with main on origin, replaying local commits on top, verified, and landing the trunk's files in one step");
        command ("commit", "commit <card> --agent A -m MESSAGE [--no-verify] [--leave-unowned]: the files the card put, made beside the trunk, verified, recorded, and only then the trunk");
        command ("land", "land [--held]: put the files given on standard input, one 'path<TAB>blob|-<TAB>mode' a line, into the shared folder whole or not at all, under landing.lock unless the caller holds it");
        command ("who", "who <path>... [--contract M]... [--worked CARD=SECONDS,...]: who holds each file and each module's contract, as the lease decides an open of it, one line of JSON each");
        command Status.usage;
        command Needing.usage;
        command Writing.usage;
        command Syncing.usage;
        command ("done", "done <card> --agent A: close the card once a commit carries it, the record holds its verification and its tests passed on the committed work");
        command Initing.usage;
        command Verifying.usage;
        command Cutting.usage;
        command Parking.usage;
        String.concat "\n" (List.map command Opening.usage);
        String.concat "\n" (List.map command Telling.usage);
        "";
        "options:"; option ("version", "", "print the version of p8b, anywhere: no project is looked for"); "  --project DIR     " ^ snd project_option ]
    @ List.map (fun (n, (value, help)) -> option (n, value, help)) (watch_options @ beat_options @ options entries)
    @ List.map (fun (n, help) -> option (n, "", help)) (watch_flags @ flags entries)
    @ [ "" ])

let parse entries args =
  let option = watch_options @ beat_options @ options entries and flag = watch_flags @ flags entries in
  let named arg = if String.length arg > 2 && String.sub arg 0 2 = "--" then Some (String.sub arg 2 (String.length arg - 2)) else None in
  let rec go c = function
    | [] -> Ok c
    | arg :: rest -> (
        match (named arg, rest) with
        | Some n, _ when List.mem_assoc n flag -> go { c with flags = n :: c.flags } rest
        | Some "project", dir :: rest -> go { c with project = dir } rest
        | Some n, value :: rest when List.mem_assoc n option -> go { c with options = (n, value) :: c.options } rest
        | _ -> Error ("unknown or incomplete option " ^ arg))
  in
  match args with
  | name :: rest when List.mem name ("build" :: "gate" :: "mark" :: "watch" :: names entries) -> go { name; project = "."; options = []; flags = [] } rest
  | name :: _ -> Error ("unknown command " ^ name)
  | [] -> Error "no command given"

let context (c : command) project =
  { Registry.project; option = (fun n -> List.assoc_opt n c.options); flag = (fun n -> List.mem n c.flags) }

let show ~all (r : Stage.report) =
  print_endline (Stage.line r);
  if all || r.outcome.status = Stage.Fail then List.iter (fun l -> print_endline ("    " ^ l)) r.outcome.detail;
  flush stdout

(* A runner that offers a job summary names the file in GITHUB_STEP_SUMMARY. The table goes there as well. *)
let summarise title reports =
  match Sys.getenv_opt "GITHUB_STEP_SUMMARY" with
  | Some file when file <> "" -> (
      try
        let oc = open_out_gen [ Open_append; Open_creat ] 0o644 file in
        output_string oc ("### " ^ title ^ "\n\n" ^ Stage.markdown reports ^ "\n");
        close_out oc
      with Sys_error _ -> ())
  | _ -> ()

let build entries (c : command) project =
  let t0 = Unix.gettimeofday () and p0 = Stage.processor () in
  let context = context c project in
  let run earlier (e : Registry.entry) =
    let s = e.make context in
    let r =
      if skips e c then Stage.skipped s ("skipped, slow. Run p8b build --" ^ e.name)
      else Stage.run ~earlier s
    in
    show ~all:false r;
    earlier @ [ r ]
  in
  let reports = List.fold_left run [] entries in
  let failed = Stage.gate_failed reports in
  let verdict = if failed = [] then "PASS" else "FAIL (" ^ String.concat ", " failed ^ ")" in
  let times = Stage.times ~seconds:(Unix.gettimeofday () -. t0) ~cpu:(Stage.processor () -. p0) in
  let title = Printf.sprintf "build %s %s in %s" project.Project.schematic.name verdict times in
  print_endline title;
  summarise title reports;
  if failed = [] then 0 else 1

let gate (c : command) project =
  let reports = List.map Stage.run (Stages.gates (context c project)) in
  List.iter (show ~all:false) reports;
  if Stage.gate_failed reports = [] then 0 else 1

let mark project =
  let file = Trunk.path ~git_dir:project.Project.git_dir ~project:project.schematic.name in
  let event = if Sys.file_exists file then Jx.parse (Proc.read_file file) else Error "no build has run here yet. Run p8b build first." in
  match Result.bind event (Trunk.mark project) with
  | Ok said -> print_endline said; 0
  | Error e -> prerr_endline ("p8b: " ^ e); 2

let watch (c : command) project =
  let every = match List.assoc_opt "every" c.options with None -> Some 20. | Some s -> float_of_string_opt s in
  match (Watch.start project ~names:(Option.value (List.assoc_opt "for" c.options) ~default:""), every) with
  | Ok w, Some every when every >= 1. -> Watch.run w ~every ~once:(List.mem "once" c.flags)
  | Error e, _ -> prerr_endline ("p8b: " ^ e); 2
  | Ok _, _ -> prerr_endline "p8b: --every takes a number of seconds, 1 or more"; 2

(* A stage that says its detail is raw under a flag gives, with that flag, what it made and nothing else, so it can be piped. *)
let single (c : command) project =
  match Registry.find c.name with
  | None -> 2
  | Some e ->
      let r = Stage.run (e.make (context c project)) in
      if raw e c then List.iter print_string r.outcome.detail else show ~all:true r;
      if r.outcome.status = Stage.Fail then 1 else 0

(* A build, a gate and a stage are long: run with --agent and --card, they beat while they run. *)
let long entries (c : command) project =
  match c.name with "build" -> build entries c project | "gate" -> gate c project | _ -> single c project

let beating (c : command) project go =
  let asked = Beat.who ~agent:(List.assoc_opt "agent" c.options) ~card:(List.assoc_opt "card" c.options) in
  match Result.bind asked (function None -> Ok () | Some w -> Beat.start project w ~doing:("p8b " ^ c.name ^ " running")) with
  | Ok () -> go ()
  | Error e -> prerr_endline ("p8b: " ^ e); 2

let run entries args =
  match parse entries args with
  | Error e -> prerr_endline ("p8b: " ^ e); prerr_string (usage entries); 2
  | Ok c -> (
      match (Project.load c.project, c.name) with
      | Error e, name -> prerr_endline ("p8b: " ^ e); if name = "gate" then 125 else 2
      | Ok project, "mark" -> mark project
      | Ok project, "watch" -> watch c project
      | Ok project, _ -> beating c project (fun () -> long entries c project))


(* Help is asked for by its word as the command, or by its option anywhere, as in p8b build --help. *)
let help_asked = function
  | "help" :: _ -> true
  | args -> List.exists (fun a -> a = "-h" || a = "--help") args

(* An ask for modules reads its own words, a card and a module, which no stage declares. *)
let ask args =
  match Result.bind (Asking.parse args) (fun (dir, a) -> Result.map (fun p -> (p, a)) (Project.load dir)) with
  | Ok (project, a) -> Asking.run project a
  | Error e -> prerr_endline ("p8b: " ^ e); 2

(* Who holds files and contracts reads its own words, paths, [--contract M], [--worked] as an open takes it and the
   project, which no stage declares. *)
let who args =
  let rec go dir worked things = function
    | "--project" :: d :: rest -> go d worked things rest
    | "--worked" :: said :: rest -> Result.bind (Asking.worked said) (fun worked -> go dir worked things rest)
    | "--contract" :: m :: rest -> go dir worked (Lease.Contract m :: things) rest
    | a :: _ when String.length a > 1 && a.[0] = '-' -> Error ("unknown or incomplete option " ^ a)
    | a :: rest -> go dir worked (Lease.File a :: things) rest
    | [] -> if things = [] then Error "say which files or contracts: p8b who <path>... --contract <module>..." else Ok (dir, worked, List.rev things)
  in
  match Result.bind (go "." [] [] args) (fun (dir, worked, paths) -> Result.map (fun p -> (p, worked, paths)) (Project.load dir)) with
  | Ok (project, worked, paths) -> Who.run ~worked project paths
  | Error e -> prerr_endline ("p8b: " ^ e); 2

(* The commands that read their own words, which no stage declares. *)
let reading =
  [ ("status", Status.main); ("needs", Needing.main); ("write", Writing.main); ("sync", Syncing.main); ("who", who);
    ("pr", Pull_request.main); ("land", Landing.main); ("follow", Following.main); ("commit", Committing.main); ("done", Finishing.main); ("init", Initing.main);
    ("verify", Verifying.main); ("judge", Verifying.judge_main); ("open", Waiting.main); ("put", Putting.main); ("try", Trying.main);
    ("claim", Claiming.main); ("cut", Cutting.main); ("draw", Cutting.draw_main); ("park", Parking.main) ]

(* The version is answered before anything is looked for, so it is told anywhere. *)
let main argv =
  if Array.length argv > 1 && argv.(1) = "--version" then (print_endline (Version.line Sys.executable_name); 0)
  else
    match (Array.to_list argv, Registry.entries ()) with
    | exception Invalid_argument e -> prerr_endline ("p8b: " ^ e); 2
    | _ :: args, _ when Telling.knows args -> Telling.main args
    | _ :: args, entries when help_asked args -> print_string (usage entries); 0
    | _ :: (("extend" | "release") :: _ as args), _ -> ask args
    | _ :: cmd :: args, _ when List.mem_assoc cmd reading -> (List.assoc cmd reading) args
    | _ :: args, entries -> run entries args
    | [], _ -> 2
