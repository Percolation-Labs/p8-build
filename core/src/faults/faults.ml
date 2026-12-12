type fault = { module_id : string; kind : string; line : int; killed_by : string list }

type report = {
  planted : int;
  caught : int;
  uncaught : fault list;
  per_test : (string * int * int) list;
  idle : string list;
}

let fault_of_json j =
  { module_id = Jx.str j "module"; kind = Jx.str j "kind"; line = Option.value (Jx.int_opt j "line") ~default:0;
    killed_by = Jx.strings j "killed_by" }

let of_json j = (Jx.strings j "tests", List.map fault_of_json (Jx.list j "faults"))

let per_module faults =
  let ids = List.fold_left (fun acc f -> if List.mem f.module_id acc then acc else f.module_id :: acc) [] faults in
  List.rev_map
    (fun id ->
      let mine = List.filter (fun f -> f.module_id = id) faults in
      (id, List.length mine, List.length (List.filter (fun f -> f.killed_by <> []) mine)))
    ids

let analyse ~tests faults =
  let seen = List.concat_map (fun f -> f.killed_by) faults in
  let all = List.sort_uniq compare (tests @ seen) in
  let count p = List.length (List.filter p faults) in
  let per_test =
    List.map (fun t -> (t, count (fun f -> List.mem t f.killed_by), count (fun f -> f.killed_by = [ t ]))) all
  in
  { planted = List.length faults; caught = count (fun f -> f.killed_by <> []);
    uncaught = List.filter (fun f -> f.killed_by = []) faults; per_test;
    idle = List.filter_map (fun (t, _, own) -> if own = 0 then Some t else None) per_test }

let lines r =
  List.map (fun f -> Printf.sprintf "uncaught  %-9s line %-4d %s" f.module_id f.line f.kind) r.uncaught
  @ List.map (fun t -> "catches nothing of its own  " ^ t) r.idle

let stage (c : Registry.context) _ =
  Stages.with_pack c "faults" (fun j ->
      let tests, planted = of_json j in
      Stages.keep
        (Db.faults_path ~git_dir:c.project.git_dir ~project:c.project.schematic.name)
        (`Assoc [ ("tests", Jx.field j "tests"); ("faults", Jx.field j "faults") ]);
      let r = analyse ~tests planted in
      let summary =
        Printf.sprintf "%d planted, %d caught, %d of %d tests catch nothing of their own" r.planted r.caught
          (List.length r.idle) (List.length r.per_test)
      in
      Stage.pass ~detail:(lines r) summary)

(* The flag carries the stage's own name, which is what makes a build skip the stage unless it is given. *)
let () =
  Registry.register
    { name = "faults"; after = [ "test" ];
      summary = "plant faults and report which tests earn their place (language pack, slow)";
      options = [ Stages.pack_option ];
      flags = [ ("faults", "build: include the faults stage, which is skipped otherwise") ];
      make = (fun c -> { Stage.name = "faults"; gates = false; run = stage c }) }
