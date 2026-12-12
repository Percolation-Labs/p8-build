(* Proof on real history: the Decisions chapter of the repository this is run in, then where its live clauses go. *)
open P8core

let projects =
  let prefixes dir =
    match Schematic.load dir with
    | Ok (s, _) -> Some (s.name, List.map (fun (m : Schematic.module_) -> m.prefix) s.modules)
    | Error _ -> None
  in
  let project top root =
    Option.map (fun (name, prefixes) -> { Decisions.name; root; prefixes }) (prefixes (Filename.concat top root))
  in
  fun top -> List.filter_map (project top) [ ""; "examples/shop" ]

let () =
  let dir = if Array.length Sys.argv > 1 then Sys.argv.(1) else "." in
  let top = match Git.toplevel dir with Ok top -> top | Error e -> failwith e in
  print_string (Decisions.chapter (Decisions.of_commits (Git.trunk top)));
  let projects = projects top in
  let count name =
    List.length (List.filter (fun (c : Clause.t) -> Decisions.project_of projects c.id = Some name) (Git.clauses top).live)
  in
  List.iter (fun (p : Decisions.project) -> Printf.printf "\n%s: %d live clauses" p.name (count p.name)) projects;
  print_newline ()
