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
