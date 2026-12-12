(* core_check PROJECT_DIR: the core's verdict on a project, one violation per line. Exit 0 clean, 1 violations, 2 no verdict. *)
open P8core

let () =
  let stop why = prerr_endline ("core_check: " ^ why); exit 2 in
  let ok = function Ok x -> x | Error why -> stop why in
  let dir = if Array.length Sys.argv > 1 then Sys.argv.(1) else stop "give the project folder" in
  let project = ok (Project.load dir) in
  let packs = match Pack.packs_dir () with Some d -> Pack.installed d | None -> stop "no packs folder. Set P8_PACKS" in
  let source_dir = Filename.concat project.root project.schematic.package in
  let pack = ok (Pack.choose ?name:project.config.pack packs ~source_dir) in
  let outcome = Contract.check project pack in
  match (outcome.status, outcome.detail) with
  | Stage.Pass, _ -> print_endline outcome.summary
  | _, [] -> stop outcome.summary
  | _, lines -> List.iter print_endline lines; exit 1
