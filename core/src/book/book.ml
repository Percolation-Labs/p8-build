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
  { file = "02-schematic.md"; title = "The schematic"; body }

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
  { file = "03-clauses.md"; title = "Clauses"; body = para ([ "# Clauses"; ""; count; "" ] @ groups @ dead) }

let stories_chapter (st : Clause.state) =
  let stories = List.filter Clause.is_story st.live in
  let lines = if stories = [] then [ "No acceptance story has been written yet." ] else List.map clause_line stories in
  { file = "04-acceptance-stories.md"; title = "Acceptance stories";
    body = para ([ "# Acceptance stories"; ""; "What the system must do, seen from outside."; "" ] @ lines) }

let keep own (st : Clause.state) = { Clause.live = List.filter own st.live; dead = List.filter own st.dead }

let chapters ?head ?(first = []) ?(more = []) ?(own = fun _ -> true) s st =
  let st = keep own st in
  let rest = first @ [ schematic_chapter s; clauses_chapter s st; stories_chapter st ] @ more in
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
  { file = "05-decisions.md"; title = "Decisions"; body = Decisions.chapter (Decisions.of_commits commits) }

type founding = { brief : string; by : string; at : float; words : string; status : string; commit : string; decided : Decisions.t list }

(* A decision as the Decisions chapter writes it, one level down, so it sits under a heading of this chapter. *)
let decisions_under decisions =
  let lower line = if String.starts_with ~prefix:"#" line then "#" ^ line else line in
  match String.split_on_char '\n' (Decisions.chapter decisions) with
  | _title :: _ :: _intro :: _ :: entries -> List.map lower entries
  | short -> short

let utc time =
  let t = Unix.gmtime time in
  Printf.sprintf "%04d-%02d-%02d %02d:%02d UTC" (t.tm_year + 1900) (t.tm_mon + 1) t.tm_mday t.tm_hour t.tm_min

let founding_chapter ?founding history =
  let lines =
    match founding with
    | Some f ->
        [ "## The brief"; ""; cell f.brief; ""; "From `README.md` as committed at the founding, commit `" ^ f.commit ^ "`."; ""; "## Accepted"; "";
          Printf.sprintf "%s accepted the founding on %s, in these words on the record: %s" f.by (utc f.at) f.words; "";
          "The schematic's status: " ^ cell f.status ^ "."; ""; "## The decisions of the founding"; "" ]
        @ (if f.decided = [] then [ "The founding pull request carried no decision." ] else decisions_under f.decided)
    | None ->
        [ "This project has no recorded founding. It was founded before a founding was put on the record, so there is no brief";
          "and no acceptance to show. Its history starts from its first decision."; ""; "## The first decision"; "" ]
        @ (match history with [] -> [ "History holds no decision yet." ] | first :: _ -> decisions_under [ first ])
  in
  { file = "01-founding.md"; title = "The founding"; body = para ([ "# The founding"; "" ] @ lines) }

(* The first paragraph of a README that is not a heading. *)
let first_paragraph text =
  let rec skip = function l :: rest when String.trim l = "" || String.starts_with ~prefix:"#" l -> skip rest | lines -> lines in
  let rec take = function l :: rest when String.trim l <> "" -> l :: take rest | _ -> [] in
  String.concat " " (List.map String.trim (take (skip (String.split_on_char '\n' text))))

(* The founding is on the record as a message of kind accepted, which names its card. The founding ends at the last
   commit of that card on the trunk: the brief is the README there, and its decisions are the ones made up to there. *)
let founding_of root ~(events : Git.event list) ~status trunk =
  let accepted = List.find_opt (fun (e : Git.event) -> e.kind = Git.Accepted) events in
  let of_card card (c : Git.commit) = List.mem ("Card: " ^ card) (List.map String.trim (String.split_on_char '\n' c.message)) in
  match accepted with
  | None -> None
  | Some e ->
      let card = Option.value e.card ~default:"" in
      let numbered = List.mapi (fun n c -> (n, c)) trunk in
      let last = List.fold_left (fun best (n, c) -> if of_card card c then Some (n, c) else best) None numbered in
      Option.map
        (fun (n, (c : Git.commit)) ->
          let readme = Option.value (Git.file_at root ~rev:c.sha ~path:"README.md") ~default:"" in
          { brief = first_paragraph readme; by = Option.value e.agent ~default:"Someone"; at = e.t; words = Jx.str e.json "text"; status;
            commit = String.sub c.sha 0 (min 7 (String.length c.sha)); decided = Decisions.of_commits (List.filteri (fun i _ -> i <= n) trunk) })
        last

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
  Result.map (List.filter_map project) (Git.project_roots repo)

let ( let* ) = Result.bind

(* What the book is compiled from, every read of Git done once; the first read that fails is the stage's error. *)
let compiled (p : Project.t) =
  let name = p.schematic.name in
  let* projects = projects p.repo in
  let* touched = Git.touched p.repo in
  let* trunk = Git.trunk p.root in
  let* events = Git.read_events p.root ~project:name in
  let* cards = Git.read_board_cards p.root ~project:name in
  let* clauses = Git.clauses p.root in
  let* head = Git.head p.root in
  let founding = founding_of p.root ~events ~status:p.schematic.status trunk in
  let first = [ founding_chapter ?founding (Decisions.of_commits trunk) ] in
  let schematic = { p.schematic with cards = p.schematic.cards @ Schematic.finished p.schematic cards } in
  let own = own_clauses ~name projects touched in
  Ok (chapters ?head ~first ~more:[ decisions_chapter trunk ] ~own schematic clauses)

let stage (c : Registry.context) _ =
  let p = c.project in
  match compiled p with
  | Error e -> Stage.fail ("could not read the history: " ^ e)
  | Ok chapters when c.flag "print" ->
      Stage.pass ~detail:(List.map (fun ch -> ch.body) chapters) (Printf.sprintf "%d chapters" (List.length chapters))
  | Ok chapters ->
      let dir = Option.value (c.option "book-dir") ~default:(List.fold_left Filename.concat p.root [ ".p8"; "book" ]) in
      write ~dir chapters;
      Stage.pass (Printf.sprintf "%d chapters" (List.length chapters))

(* The book needs nothing from the trunk stage. It names it so the build keeps the order it has always printed. *)
let () =
  Registry.register
    { name = "book"; after = [ "trunk" ]; summary = "regenerate the book from Git history";
      options = [ ("book-dir", "DIR", "write the book here (default: <project>/.p8/book)") ];
      flags = [ ("print", "book: print the chapters and write nothing") ]; opt_in = false; raw = Some "print";
      make = (fun c -> { Stage.name = "book"; gates = false; run = stage c }) }
