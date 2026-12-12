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

let chapters ?head s st =
  let rest = [ schematic_chapter s; clauses_chapter s st; stories_chapter st ] in
  let from = match head with Some h -> [ ""; "Compiled from commit `" ^ h ^ "`. Do not edit, it is rebuilt on every build." ] | None -> [] in
  let index =
    { file = "00-index.md"; title = "The book";
      body = para ([ "# The book of " ^ s.name ] @ from @ [ "" ] @ List.map (fun c -> Printf.sprintf "- [%s](%s)" c.title c.file) rest) }
  in
  index :: rest

let write ~dir chapters =
  Proc.mkdir_p dir;
  List.iter (fun c -> Proc.write_file (Filename.concat dir c.file) c.body) chapters

let stage (c : Registry.context) _ =
  let p = c.project in
  let chapters = chapters ?head:(Git.head p.root) p.schematic (Git.clauses p.root) in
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
      options = [ ("book-dir", "write the book here (default: <project>/.p8/book)") ];
      flags = [ ("print", "book: print the chapters and write nothing") ];
      make = (fun c -> { Stage.name = "book"; gates = false; run = stage c }) }
