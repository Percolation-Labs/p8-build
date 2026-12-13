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
  | None, (Some "core" | None) -> Ok (List.filter (fun (s : Scenario.t) -> s.core) all)
  | None, Some "all" -> Ok all
  | None, Some other -> Error ("--set takes core or all, not " ^ other)

let blobs w (run : Scenario_run.t) =
  List.fold_right
    (fun x acc -> let* xs = acc in let* b = Scenario_facts.blob_of w x.Scenario_agent.text in Ok ((x, b) :: xs))
    run.writes (Ok [])

let measured (c : Registry.context) breaking (s : Scenario.t) =
  let tool = Scenario_world.tool ~repo:c.project.repo in
  let* w = Scenario_world.make tool s ~now:(Unix.gettimeofday ()) in
  let run = Scenario_run.run w s ~limit:real_limit in
  let* () = match breaking with Some b -> Scenario_break.apply w run b | None -> Ok () in
  let* facts = Scenario_facts.read w run in
  let* blobs = blobs w run in
  if not (c.flag "keep") then Scenario_world.remove w;
  Ok (J.judge s run facts ~blobs)

let write_json out (j : J.t) =
  Proc.mkdir_p out;
  Proc.write_file (Filename.concat out (j.id ^ ".json")) (Yojson.Safe.pretty_to_string (J.to_json j) ^ "\n")

(* With --break the stage passes only when the broken invariant is the one reported, in every scenario. *)
let verdict breaking (js : J.t list) =
  match breaking with
  | None -> List.concat_map (fun (j : J.t) -> List.map (fun f -> j.id ^ ": " ^ f) (J.failed j)) js
  | Some b ->
      let bit (j : J.t) = List.exists (fun (i : J.invariant) -> i.name = Scenario_break.invariant b && not i.held) j.invariants in
      List.filter_map (fun (j : J.t) -> if bit j then None else Some (j.id ^ ": the broken invariant " ^ Scenario_break.invariant b ^ " was not reported")) js

let one c breaking out (s : Scenario.t) =
  let r = measured c breaking s in
  (match r with
   | Ok j -> write_json out j; print_endline (J.row j ^ (match breaking with Some b -> "  (broken: " ^ Scenario_break.name b ^ ")" | None -> ""))
   | Error e -> print_endline (Printf.sprintf "| %s | %s | could not run: %s |" s.id s.title e));
  flush stdout;
  r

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
          let results = List.map (one c breaking out) picked in
          let errors = List.filter_map (function Error e -> Some e | Ok _ -> None) results in
          let js = List.filter_map Result.to_option results in
          let bad = errors @ verdict breaking js in
          let summary = Printf.sprintf "%d scenarios run, metrics in %s" (List.length js) out in
          if bad = [] then Stage.pass summary else Stage.fail ~detail:bad (summary ^ "; " ^ string_of_int (List.length bad) ^ " failed"))

(* A project with no catalogue, such as the shop, has nothing to measure, and says so. *)
let run (c : Registry.context) _ =
  if Sys.file_exists (catalogue_dir c.project) then measure c
  else Stage.skip ("no scenarios in this project: " ^ catalogue_dir c.project ^ " is not there")

let () =
  Registry.register
    { name = "scenarios"; after = [];
      summary = "scripted agents on their own clones against the real tool: the catalogue's metrics and invariants";
      options = [ ("set", "WHICH", "scenarios: core (default), the set every build runs, or all, the nightly and release catalogue");
                  ("only", "IDS", "scenarios: run these, after commas, as S1,S4");
                  ("out", "DIR", "scenarios: write each scenario's metrics as JSON here");
                  ("break", "NAME", "scenarios: break one invariant on purpose; passes only if it is reported") ];
      flags = [ ("keep", "scenarios: keep each scenario's clones and origin") ]; opt_in = false; raw = None;
      make = (fun c -> { Stage.name = "scenarios"; gates = true; run = run c }) }
