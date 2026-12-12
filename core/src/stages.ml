type options = { pack_name : string option; book_dir : string option; print_book : bool }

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
      (fun () ->
        with_pack p o "check" (fun j ->
            let problems = List.map (fun x -> Jx.str x "message") (Jx.list j "problems") in
            if Jx.bool j "ok" && problems = [] then Stage.pass "schematic and code agree"
            else Stage.fail ~detail:problems (Printf.sprintf "%d problems" (List.length problems)))) }

let test p o =
  { Stage.name = "test"; gates = true;
    run =
      (fun () ->
        with_pack p o "test" (fun j ->
            let n k = Option.value (Jx.int_opt j k) ~default:0 in
            let summary = Printf.sprintf "%d passed, %d failed, %d skipped" (n "passed") (n "failed" + n "errors") (n "skipped") in
            if Jx.bool j "ok" then Stage.pass summary else Stage.fail ~detail:(Jx.strings j "failures" @ Jx.strings j "tail") summary)) }

let faults p o =
  { Stage.name = "faults"; gates = false;
    run =
      (fun () ->
        with_pack p o "faults" (fun j ->
            let r = Faults.analyse ~tests:(Jx.strings j "tests") (List.map Faults.fault_of_json (Jx.list j "faults")) in
            let summary =
              Printf.sprintf "%d planted, %d caught, %d of %d tests catch nothing of their own" r.planted r.caught
                (List.length r.idle) (List.length r.per_test)
            in
            Stage.pass ~detail:(Faults.lines r) summary)) }

let book (p : Project.t) o =
  { Stage.name = "book"; gates = false;
    run =
      (fun () ->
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
      (fun () ->
        let facts = Db.facts ~trunk:(Git.trunk p.root) ~events:(Git.events p.root ~project:p.schematic.name) in
        let file = Db.path ~git_dir:p.git_dir ~project:p.schematic.name in
        Db.write file facts;
        let board = if Git.board_ref p.root = None then ", no board branch found" else "" in
        Stage.pass (Printf.sprintf "%d facts in %s%s" (List.length facts) file board)) }

let all p o = [ check p o; test p o; faults p o; book p o; db p o ]
let find name p o = List.find_opt (fun (s : Stage.t) -> s.name = name) (all p o)
