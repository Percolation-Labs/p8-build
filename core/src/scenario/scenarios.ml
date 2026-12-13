module J = Scenario_judge

let ( let* ) = Result.bind
let real_limit = 300.

let catalogue_dir (p : Project.t) = Filename.concat (Filename.concat p.root "core") "scenarios"

(* The catalogue: every .scn file under core/scenarios of the project, by name. *)
let catalogue (p : Project.t) =
  let dir = catalogue_dir p in
  if not (Sys.file_exists dir) then Error ("no catalogue at " ^ dir)
  else
    let files = List.sort compare (List.filter (fun f -> Filename.check_suffix f ".scn") (Array.to_list (Sys.readdir dir))) in
    let read f = Result.map_error (fun e -> f ^ ": " ^ e) (Scenario.parse (Proc.read_file (Filename.concat dir f))) in
    List.fold_right (fun f acc -> Result.bind acc (fun xs -> Result.map (fun x -> x :: xs) (read f))) files (Ok [])

let chosen (c : Registry.context) (all : Scenario.t list) =
  match (c.option "only", c.option "set") with
  | Some ids, _ ->
      let ids = String.split_on_char ',' ids in
      let missing = List.filter (fun i -> not (List.exists (fun (s : Scenario.t) -> s.id = i) all)) ids in
      if missing = [] then Ok (List.filter (fun (s : Scenario.t) -> List.mem s.id ids) all) else Error ("no scenario " ^ String.concat ", " missing)
  | None, Some "push" -> Ok (List.filter (fun (s : Scenario.t) -> s.tier = Push) all)
  | None, (Some "trunk" | None) -> Ok (List.filter (fun (s : Scenario.t) -> s.tier <> Nightly) all)
  | None, Some "all" -> Ok all
  | None, Some other -> Error ("--set takes push, trunk or all, not " ^ other)

let blobs w (run : Scenario_run.t) =
  List.fold_right
    (fun x acc -> let* xs = acc in let* b = Scenario_facts.blob_of w x.Scenario_agent.text in Ok ((x, b) :: xs))
    run.writes (Ok [])

(* Processor seconds of this process and of every command it has waited for. *)
let processor () = let t = Unix.times () in t.tms_utime +. t.tms_stime +. t.tms_cutime +. t.tms_cstime

let measured (c : Registry.context) breaking (s : Scenario.t) =
  let cpu0 = processor () in
  let tool = Scenario_world.tool ~repo:c.project.repo in
  let* w = Scenario_world.make tool s ~now:(Unix.gettimeofday ()) in
  let run = Scenario_run.run w s ~limit:real_limit in
  let* () = match breaking with Some b -> Scenario_break.apply w run b | None -> Ok () in
  let* facts = Scenario_facts.read w run in
  let* blobs = blobs w run in
  if not (c.flag "keep") then Scenario_world.remove w;
  Ok (J.judge s run facts ~blobs ~cpu:(processor () -. cpu0))

let write_json out (j : J.t) =
  Proc.mkdir_p out;
  Proc.write_file (Filename.concat out (j.id ^ ".json")) (Yojson.Safe.pretty_to_string (J.to_json j) ^ "\n")

(* What one scenario's run says to the stage: its row of the table, and what fails the stage, if anything. *)
type outcome = { row : string; problems : string list }

(* With --break a run passes only when the broken invariant is the one reported. *)
let problems breaking (j : J.t) =
  match breaking with
  | None -> List.map (fun f -> j.id ^ ": " ^ f) (J.failed j)
  | Some b ->
      let bit = List.exists (fun (i : J.invariant) -> i.name = Scenario_break.invariant b && not i.held) j.invariants in
      if bit then [] else [ j.id ^ ": the broken invariant " ^ Scenario_break.invariant b ^ " was not reported" ]

let outcome c breaking out (s : Scenario.t) =
  match measured c breaking s with
  | Ok j ->
      write_json out j;
      { row = J.row j ^ (match breaking with Some b -> "  (broken: " ^ Scenario_break.name b ^ ")" | None -> ""); problems = problems breaking j }
  | Error e -> { row = Printf.sprintf "| %s | %s | could not run: %s |" s.id s.title e; problems = [ s.id ^ ": " ^ e ] }

(* Each scenario runs in a process of its own, in a world of its own, so the set takes as long as its slowest run. *)
let started c breaking out (s : Scenario.t) =
  let file = Filename.temp_file "p8scn" ".result" in
  flush_all ();
  match Unix.fork () with
  | 0 ->
      let o = outcome c breaking out s in
      Proc.write_file file (String.concat "\n" (o.row :: o.problems));
      Unix._exit 0
  | pid -> (s, pid, file)

let collected ((s : Scenario.t), pid, file) =
  let rec wait () = try ignore (Unix.waitpid [] pid) with Unix.Unix_error (Unix.EINTR, _, _) -> wait () in
  wait ();
  let text = try Proc.read_file file with Sys_error _ -> "" in
  (try Sys.remove file with Sys_error _ -> ());
  match String.split_on_char '\n' text with
  | row :: problems when row <> "" -> { row; problems = List.filter (( <> ) "") problems }
  | _ -> { row = Printf.sprintf "| %s | %s | the run ended with no result |" s.id s.title; problems = [ s.id ^ ": the run ended with no result" ] }

(* At most [jobs] runs at once, each printed in the order of the catalogue as it ends. *)
let rec in_batches c breaking out jobs = function
  | [] -> []
  | picked ->
      let now = List.filteri (fun i _ -> i < jobs) picked and later = List.filteri (fun i _ -> i >= jobs) picked in
      let done_ = List.map (fun r -> let o = collected r in print_endline o.row; flush stdout; o) (List.map (started c breaking out) now) in
      done_ @ in_batches c breaking out jobs later

let jobs (c : Registry.context) = match Option.bind (c.option "jobs") int_of_string_opt with Some n when n > 0 -> n | Some _ | None -> 6

let measure (c : Registry.context) =
  let out = Option.value (c.option "out") ~default:(Filename.concat (Filename.concat c.project.git_dir "p8") "scenarios") in
  let breaking = Option.map Scenario_break.of_name (c.option "break") in
  match (catalogue c.project, breaking) with
  | Error e, _ | _, Some (Error e) -> Stage.fail e
  | Ok all, breaking -> (
      let breaking = Option.map Result.get_ok breaking in
      match chosen c all with
      | Error e -> Stage.fail e
      | Ok picked ->
          print_endline J.header;
          let outcomes = in_batches c breaking out (jobs c) picked in
          let bad = List.concat_map (fun o -> o.problems) outcomes in
          let summary = Printf.sprintf "%d scenarios run, %d at a time, metrics in %s" (List.length outcomes) (jobs c) out in
          if bad = [] then Stage.pass summary else Stage.fail ~detail:bad (summary ^ "; " ^ string_of_int (List.length bad) ^ " failed"))

(* A project with no catalogue, such as the shop, has nothing to measure, and says so. *)
let run (c : Registry.context) _ =
  if Sys.file_exists (catalogue_dir c.project) then measure c
  else Stage.skip ("no scenarios in this project: " ^ catalogue_dir c.project ^ " is not there")

let () =
  Registry.register
    { name = "scenarios"; after = [];
      summary = "scripted agents on their own clones against the real tool: the catalogue's metrics and invariants";
      options = [ ("set", "WHICH", "scenarios: push, the set run before a push; trunk (default), those and the trunk's, which p8b build runs; or all, nightly and for a release");
                  ("only", "IDS", "scenarios: run these, after commas, as S1,S4");
                  ("out", "DIR", "scenarios: write each scenario's metrics as JSON here");
                  ("jobs", "N", "scenarios: run at most N scenarios at once, each in a process and a world of its own (default 6)");
                  ("break", "NAME", "scenarios: break one invariant on purpose; passes only if it is reported") ];
      flags = [ ("keep", "scenarios: keep each scenario's clones and origin") ]; opt_in = false; raw = None;
      make = (fun c -> { Stage.name = "scenarios"; gates = true; run = run c }) }
