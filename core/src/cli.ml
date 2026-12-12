let usage =
  String.concat "\n"
    [ "p8b: the P8 Build master builder"; ""; "usage: p8b <command> [options]"; ""; "commands:";
      "  build    run every stage in order: check, test, faults, trunk, book, db, site";
      "  check    schematic against code: arrows, interfaces, test cap, quality limits (language pack)";
      "  test     run the tests (language pack)";
      "  faults   plant faults and report which tests earn their place (language pack, slow)";
      "  trunk    count the merges since the last clean trunk (p8-good) and, if a gate fails, trace the break with bisect";
      "  book     regenerate the book from Git history";
      "  db       rebuild the facts file from Git history";
      "  site     write a static, read-only view of the project: data.json, data.js and index.html";
      "  gate     run only the gating stages. Exit 0 pass, 1 fail, 125 could not start. Bisect runs this";
      "  mark     record the last build here in Git: one commit on p8-builds, and p8-good moves if it was clean"; ""; "options:";
      "  --faults          build: include the faults stage, which is skipped otherwise";
      "  --project DIR     run against the project at or above DIR (default: the current folder)";
      "  --pack NAME       use this language pack";
      "  --book-dir DIR    write the book here (default: <project>/.p8/book)";
      "  --site-dir DIR    write the site here (default: <project>/.p8/site)";
      "  --print           book: print the chapters and write nothing"; "" ]

type command = { name : string; faults : bool; project : string; options : Stages.options }

let commands = [ "build"; "check"; "test"; "faults"; "trunk"; "book"; "db"; "site"; "gate"; "mark" ]

let parse args =
  let rec go c = function
    | [] -> Ok c
    | "--faults" :: rest -> go { c with faults = true } rest
    | "--print" :: rest -> go { c with options = { c.options with print_book = true } } rest
    | "--project" :: dir :: rest -> go { c with project = dir } rest
    | "--pack" :: name :: rest -> go { c with options = { c.options with pack_name = Some name } } rest
    | "--book-dir" :: dir :: rest -> go { c with options = { c.options with book_dir = Some dir } } rest
    | "--site-dir" :: dir :: rest -> go { c with options = { c.options with site_dir = Some dir } } rest
    | other :: _ -> Error ("unknown or incomplete option " ^ other)
  in
  match args with
  | name :: rest when List.mem name commands ->
      go { name; faults = false; project = "."; options = { pack_name = None; book_dir = None; print_book = false; site_dir = None } } rest
  | name :: _ -> Error ("unknown command " ^ name)
  | [] -> Error "no command given"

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

let build (c : command) project =
  let t0 = Unix.gettimeofday () in
  let run earlier (s : Stage.t) =
    let r = if s.name = "faults" && not c.faults then Stage.skipped s "skipped, slow. Run p8b build --faults" else Stage.run ~earlier s in
    show ~all:false r;
    earlier @ [ r ]
  in
  let reports = List.fold_left run [] (Stages.all project c.options) in
  let failed = Stage.gate_failed reports in
  let verdict = if failed = [] then "PASS" else "FAIL (" ^ String.concat ", " failed ^ ")" in
  let title = Printf.sprintf "build %s %s in %.2fs" project.Project.schematic.name verdict (Unix.gettimeofday () -. t0) in
  print_endline title;
  summarise title reports;
  if failed = [] then 0 else 1

let gate (c : command) project =
  let reports = List.map Stage.run (List.filter (fun (s : Stage.t) -> s.gates) (Stages.all project c.options)) in
  List.iter (show ~all:false) reports;
  if Stage.gate_failed reports = [] then 0 else 1

let mark project =
  let file = Db.trunk_path ~git_dir:project.Project.git_dir ~project:project.schematic.name in
  let event = if Sys.file_exists file then Jx.parse (Proc.read_file file) else Error "no build has run here yet. Run p8b build first." in
  match Result.bind event (Trunk.mark project) with
  | Ok said -> print_endline said; 0
  | Error e -> prerr_endline ("p8b: " ^ e); 2

let single (c : command) project =
  match Stages.find c.name project c.options with
  | None -> 2
  | Some s ->
      let r = Stage.run s in
      if c.name = "book" && c.options.print_book then List.iter print_string r.outcome.detail else show ~all:true r;
      if r.outcome.status = Stage.Fail then 1 else 0

let main argv =
  match Array.to_list argv with
  | _ :: ("-h" | "--help" | "help") :: _ -> print_string usage; 0
  | _ :: args -> (
      match parse args with
      | Error e -> prerr_endline ("p8b: " ^ e); prerr_string usage; 2
      | Ok c -> (
          match (Project.load c.project, c.name) with
          | Error e, name -> prerr_endline ("p8b: " ^ e); if name = "gate" then 125 else 2
          | Ok project, "build" -> build c project
          | Ok project, "gate" -> gate c project
          | Ok project, "mark" -> mark project
          | Ok project, _ -> single c project))
  | [] -> 2
