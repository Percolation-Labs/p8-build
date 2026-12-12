type chapter = { file : string; title : string; body : string }

let para lines = String.concat "\n" lines ^ "\n"
let cell = function "" -> "-" | s -> s

let schematic_chapter (s : Schematic.t) =
  let modules =
    List.map
      (fun (m : Schematic.module_) ->
        Printf.sprintf "| %s | %s | %s | %s | %s |" m.id m.name m.layer (cell (Option.value m.tier ~default:"")) (cell m.prefix))
      s.modules
  in
  let arrows = List.map (fun (a, b) -> Printf.sprintf "    %s --> %s" a b) s.arrows in
  let lone =
    List.filter_map
      (fun (m : Schematic.module_) ->
        if List.exists (fun (a, b) -> a = m.id || b = m.id) s.arrows then None else Some ("    " ^ m.id))
      s.modules
  in
  let cards =
    List.map
      (fun (c : Schematic.card) ->
        Printf.sprintf "- **%s** (%s): %s. Box: %s" c.card_id c.module_id c.title
          (String.concat ", " (List.map (fun b -> "`" ^ b ^ "`") c.box)))
      s.cards
  in
  let body =
    para
      ([ "# The schematic"; ""; "Project `" ^ s.name ^ "`, package `" ^ s.package ^ "`. Status: " ^ cell s.status ^ "."; "" ]
      @ (if s.about = "" then [] else [ s.about; "" ])
      @ [ "## Modules"; ""; "| id | name | layer | tier | clause prefix |"; "|---|---|---|---|---|" ]
      @ modules
      @ [ ""; "## Arrows"; ""; "An arrow from A to B means A may import the interface of B. Nothing else may be imported."; "";
          "```mermaid"; "graph TD" ]
      @ arrows @ lone
      @ [ "```"; ""; "## Cards"; "" ]
      @ cards)
  in
  { file = "01-schematic.md"; title = "The schematic"; body }

let clause_line (c : Clause.t) = Printf.sprintf "- **%s** %s (`%s`)" c.id c.text c.commit

(* Group a list sorted by id into (prefix, clauses), keeping the order. *)
let by_prefix clauses =
  List.fold_left
    (fun groups (c : Clause.t) ->
      let p = Clause.prefix c.id in
      match groups with
      | (q, cs) :: rest when q = p -> (q, c :: cs) :: rest
      | _ -> (p, [ c ]) :: groups)
    [] clauses
  |> List.rev_map (fun (p, cs) -> (p, List.rev cs))

let clauses_chapter s (st : Clause.state) =
  let heading p =
    match Schematic.module_of_prefix s p with
    | Some m -> Printf.sprintf "## %s: %s" p m.name
    | None -> "## " ^ p
  in
  let groups = List.concat_map (fun (p, cs) -> [ heading p; "" ] @ List.map clause_line cs @ [ "" ]) (by_prefix st.live) in
  let dead =
    if st.dead = [] then []
    else [ "## Superseded"; "" ] @ List.map (fun (c : Clause.t) -> Printf.sprintf "- ~~%s~~ %s (`%s`)" c.id c.text c.commit) st.dead
  in
  let count = Printf.sprintf "%d live, %d superseded." (List.length st.live) (List.length st.dead) in
  { file = "02-clauses.md"; title = "Clauses"; body = para ([ "# Clauses"; ""; count; "" ] @ groups @ dead) }

let stories_chapter (st : Clause.state) =
  let stories = List.filter Clause.is_story st.live in
  let lines = if stories = [] then [ "No acceptance story has been written yet." ] else List.map clause_line stories in
  { file = "03-acceptance-stories.md"; title = "Acceptance stories";
    body = para ([ "# Acceptance stories"; ""; "What the system must do, seen from outside."; "" ] @ lines) }

let keep own (st : Clause.state) = { Clause.live = List.filter own st.live; dead = List.filter own st.dead }

let chapters ?head ?(more = []) ?(own = fun _ -> true) s st =
  let st = keep own st in
  let rest = [ schematic_chapter s; clauses_chapter s st; stories_chapter st ] @ more in
  let from = match head with Some h -> [ ""; "Compiled from commit `" ^ h ^ "`. Do not edit, it is rebuilt on every build." ] | None -> [] in
  let index =
    { file = "00-index.md"; title = "The book";
      body = para ([ "# The book of " ^ s.name ] @ from @ [ "" ] @ List.map (fun c -> Printf.sprintf "- [%s](%s)" c.title c.file) rest) }
  in
  index :: rest

let write ~dir chapters =
  Proc.mkdir_p dir;
  List.iter (fun c -> Proc.write_file (Filename.concat dir c.file) c.body) chapters

let decisions_chapter commits =
  { file = "04-decisions.md"; title = "Decisions"; body = Decisions.chapter (Decisions.of_commits commits) }

(* One history holds every project of the repository, so the book of one leaves out the clauses of the others. *)
let own_clauses ~name projects touched (c : Clause.t) =
  let paths = Option.map snd (List.find_opt (fun (sha, _) -> String.starts_with ~prefix:c.commit sha) touched) in
  Decisions.project_of ?paths projects c.id = Some name

(* Every project the repository tracks, read from its own schematic. One that does not load is left out. *)
let projects repo =
  let project root =
    match Schematic.load (Filename.concat repo root) with
    | Ok (s, _) -> Some { Decisions.name = s.name; root; prefixes = List.map (fun (m : Schematic.module_) -> m.prefix) s.modules }
    | Error _ -> None
  in
  List.filter_map project (Git.project_roots repo)

let stage (c : Registry.context) _ =
  let p = c.project in
  let own = own_clauses ~name:p.schematic.name (projects p.repo) (Git.touched p.repo) in
  let chapters = chapters ?head:(Git.head p.root) ~more:[ decisions_chapter (Git.trunk p.root) ] ~own p.schematic (Git.clauses p.root) in
  let n = List.length chapters in
  if c.flag "print" then Stage.pass ~detail:(List.map (fun ch -> ch.body) chapters) (Printf.sprintf "%d chapters" n)
  else begin
    let dir = Option.value (c.option "book-dir") ~default:(List.fold_left Filename.concat p.root [ ".p8"; "book" ]) in
    write ~dir chapters;
    Stage.pass (Printf.sprintf "%d chapters in %s" n dir)
  end

(* The book needs nothing from the trunk stage. It names it so the build keeps the order it has always printed. *)
let () =
  Registry.register
    { name = "book"; after = [ "trunk" ]; summary = "regenerate the book from Git history";
      options = [ ("book-dir", "DIR", "write the book here (default: <project>/.p8/book)") ];
      flags = [ ("print", "book: print the chapters and write nothing") ]; opt_in = false; raw = Some "print";
      make = (fun c -> { Stage.name = "book"; gates = false; run = stage c }) }
