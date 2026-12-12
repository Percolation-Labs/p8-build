type options = { pack_name : string option; book_dir : string option; print_book : bool; site_dir : string option }

let ( let* ) = Result.bind

let ask (p : Project.t) o verb =
  let* dir = Option.to_result ~none:"no packs folder found. Set P8_PACKS." (Pack.packs_dir ()) in
  let name = match o.pack_name with Some n -> Some n | None -> p.config.pack in
  let* pack = Pack.choose ?name (Pack.installed dir) ~source_dir:(Filename.concat p.root p.schematic.package) in
  Pack.call pack ~verb (Pack.request ~verb ~root:p.root ~repo:p.repo p.schematic p.config)

let with_pack p o verb f = match ask p o verb with Error e -> Stage.fail e | Ok j -> f j

let check p o =
  { Stage.name = "check"; gates = true;
    run =
      (fun _ ->
        with_pack p o "check" (fun j ->
            let problems = List.map (fun x -> Jx.str x "message") (Jx.list j "problems") in
            if Jx.bool j "ok" && problems = [] then Stage.pass "schematic and code agree"
            else Stage.fail ~detail:problems (Printf.sprintf "%d problems" (List.length problems)))) }

let test p o =
  { Stage.name = "test"; gates = true;
    run =
      (fun _ ->
        with_pack p o "test" (fun j ->
            let n k = Option.value (Jx.int_opt j k) ~default:0 in
            let summary = Printf.sprintf "%d passed, %d failed, %d skipped" (n "passed") (n "failed" + n "errors") (n "skipped") in
            if Jx.bool j "ok" then Stage.pass summary else Stage.fail ~detail:(Jx.strings j "failures" @ Jx.strings j "tail") summary)) }

let faults p o =
  { Stage.name = "faults"; gates = false;
    run =
      (fun _ ->
        with_pack p o "faults" (fun j ->
            let tests, planted = Faults.of_json j in
            let kept = Db.faults_path ~git_dir:p.git_dir ~project:p.schematic.name in
            Proc.mkdir_p (Filename.dirname kept);
            Proc.write_file kept (Jx.to_line (`Assoc [ ("tests", Jx.field j "tests"); ("faults", Jx.field j "faults") ]) ^ "\n");
            let r = Faults.analyse ~tests planted in
            let summary =
              Printf.sprintf "%d planted, %d caught, %d of %d tests catch nothing of their own" r.planted r.caught
                (List.length r.idle) (List.length r.per_test)
            in
            Stage.pass ~detail:(Faults.lines r) summary)) }

(* The command bisect runs at each step: this same executable, gating stages only, on the checkout it is given. *)
let gate_command o dir =
  let exe = try Unix.realpath Sys.executable_name with Unix.Unix_error _ -> Sys.executable_name in
  [ exe; "gate"; "--project"; dir ] @ match o.pack_name with Some n -> [ "--pack"; n ] | None -> []

let trunk (p : Project.t) o =
  { Stage.name = "trunk"; gates = false;
    run =
      (fun earlier ->
        let gates = List.filter (fun (r : Stage.report) -> r.stage.gates) earlier in
        let gates = if gates = [] then List.map Stage.run [ check p o; test p o ] else gates in
        let r = Trunk.find p ~broke:(Stage.gate_failed gates <> []) ~gate:(gate_command o) in
        let kept = Db.trunk_path ~git_dir:p.git_dir ~project:p.schematic.name in
        Proc.mkdir_p (Filename.dirname kept);
        Proc.write_file kept (Jx.to_line (Trunk.to_json ~project:p.schematic.name ~t:(Unix.gettimeofday ()) r) ^ "\n");
        Stage.pass (Trunk.summary r)) }

let book (p : Project.t) o =
  { Stage.name = "book"; gates = false;
    run =
      (fun _ ->
        let chapters = Book.chapters ?head:(Git.head p.root) p.schematic (Git.clauses p.root) in
        let n = List.length chapters in
        if o.print_book then Stage.pass ~detail:(List.map (fun (c : Book.chapter) -> c.body) chapters) (Printf.sprintf "%d chapters" n)
        else begin
          let dir = Option.value o.book_dir ~default:(List.fold_left Filename.concat p.root [ ".p8"; "book" ]) in
          Book.write ~dir chapters;
          Stage.pass (Printf.sprintf "%d chapters in %s" n dir)
        end) }

let db (p : Project.t) _ =
  { Stage.name = "db"; gates = false;
    run =
      (fun _ ->
        let name = p.schematic.name in
        let facts = Db.facts ~builds:(Git.events ~branch:"p8-builds" p.root ~project:name) ~trunk:(Git.trunk p.root) ~events:(Git.events p.root ~project:name) () in
        let file = Db.path ~git_dir:p.git_dir ~project:p.schematic.name in
        Db.write file facts;
        let board = if Git.board_ref p.root = None then ", no board branch found" else "" in
        Stage.pass (Printf.sprintf "%d facts in %s%s" (List.length facts) file board)) }

let now_utc () =
  let t = Unix.gmtime (Unix.time ()) in
  Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02dZ" (t.tm_year + 1900) (t.tm_mon + 1) t.tm_mday t.tm_hour t.tm_min t.tm_sec

let kept_json file = if Sys.file_exists file then Result.to_option (Jx.parse (Proc.read_file file)) else None

let kept_faults (p : Project.t) =
  let file = Db.faults_path ~git_dir:p.git_dir ~project:p.schematic.name in
  if Sys.file_exists file then Option.map Faults.of_json (Result.to_option (Jx.parse (Proc.read_file file))) else None

let site (p : Project.t) o =
  { Stage.name = "site"; gates = false;
    run =
      (fun earlier ->
        let name = p.schematic.name in
        let data =
          Site.data
            { Site.generated = now_utc (); commit = Git.head p.root; schematic = p.schematic; config = p.config;
              board = Git.board_cards p.root ~project:name; events = Git.events p.root ~project:name; trunk = Git.trunk p.root;
              clauses = Git.clauses p.root; stages = earlier; faults = kept_faults p;
              trunk_builds = Git.events ~branch:"p8-builds" p.root ~project:name;
              last_trunk = kept_json (Db.trunk_path ~git_dir:p.git_dir ~project:name) }
        in
        let dir = Option.value o.site_dir ~default:(List.fold_left Filename.concat p.root [ ".p8"; "site" ]) in
        Site.write ~dir data;
        Stage.pass (Printf.sprintf "%d files in %s" (List.length Site.files) dir)) }

let all p o = [ check p o; test p o; faults p o; trunk p o; book p o; db p o; site p o ]
let find name p o = List.find_opt (fun (s : Stage.t) -> s.name = name) (all p o)
