(* The chapters of the book. *)
open P8core
open Support

let book_tests () =
  let s = Result.get_ok (Schematic.of_string ~default_name:"x" schematic_text) in
  let st = Clause.of_commits [ ("a", "Clause: STK-1: one\nClause: STORY-1: a story\nClause: ZZ-1: other") ] in
  let clauses = (Book.clauses_chapter s st).body and stories = (Book.stories_chapter st).body in
  check "clauses are grouped under the module that owns the prefix" (has "## STK: Stock" clauses && has "## ZZ\n" clauses && has "**STK-1** one" clauses);
  check "the stories chapter holds only stories" (has "STORY-1" stories && not (has "STK-1" stories));
  check "the schematic chapter draws the arrows" (has "stock --> store" (Book.schematic_chapter s).body);
  check "the book has an index and three chapters" (List.length (Book.chapters s st) = 4)

let whole_book_tests () =
  let s = Result.get_ok (Schematic.of_string ~default_name:"x" schematic_text) in
  let st = Clause.of_commits [ ("aaaaaaa1", "Clause: STK-1: one\nClause: ZZ-1: other"); ("bbbbbbb2", "Clause: YY-1: elsewhere") ] in
  let decision = "x: y\n\nDecision: No patterns\n\n## Context\nc\n## Decision\nd\n## Consequences\ne\n## Alternatives rejected\nf\n" in
  let more = [ Book.decisions_chapter [ { Git.sha = "ccccccc3"; author = "a"; time = 0.; message = decision } ] ] in
  let projects =
    [ { Decisions.name = "shop"; root = "examples/shop"; prefixes = [ "STK" ] }; { Decisions.name = "root"; root = ""; prefixes = [] } ]
  in
  let touched = [ ("aaaaaaa1ff", [ "examples/shop/a.py" ]); ("bbbbbbb2ff", [ "core/x.ml" ]) ] in
  let book = Book.chapters ~more ~own:(Book.own_clauses ~name:"shop" projects touched) s st in
  let body file = (List.find (fun (c : Book.chapter) -> c.file = file) book).body in
  check "BOK-1 an extra chapter is in the book and in its index" (List.length book = 5 && has "[Decisions](05-decisions.md)" (body "00-index.md"));
  check "BOK-3 the decisions chapter holds the decisions of the commits" (has "No patterns" (body "05-decisions.md"));
  check "BOK-2 the book of a project leaves out the clauses of the others"
    (has "STK-1" (body "03-clauses.md") && has "ZZ-1" (body "03-clauses.md") && not (has "YY-1" (body "03-clauses.md")));
  let decided = Decisions.of_commits [ { Git.sha = "ccccccc3"; author = "a"; time = 0.; message = decision } ] in
  let founding = { Book.brief = "Tally counts things."; by = "Sam Reed"; at = 86400.; words = "Sam Reed accepts"; status = "Signed off by Sam Reed on 1970-01-02"; commit = "ccccccc"; decided } in
  let founded = Book.founding_chapter ~founding decided and unfounded = (Book.founding_chapter decided).body in
  let opened = Book.chapters ~first:[ founded ] s st in
  check "BOK-4 the founding is the first chapter of the book, after the index" ((List.nth opened 1).file = "01-founding.md" && has "[The founding](01-founding.md)" (List.hd opened).body);
  check "BOK-5 the founding holds the brief, who accepted it and when, the status and its decisions"
    (has "Tally counts things." founded.body && has "Sam Reed accepted the founding on 1970-01-02 00:00 UTC" founded.body
    && has "Signed off by Sam Reed" founded.body && has "### 1. No patterns" founded.body && has "#### Context" founded.body);
  check "BOK-6 a project with no recorded founding says so and starts from its first decision"
    (has "no recorded founding" unfounded && has "### 1. No patterns" unfounded && has "History holds no decision yet." (Book.founding_chapter []).body);
  check "BOK-5 the brief is the first paragraph under the title" (Book.first_paragraph "# tally\n\nTally counts\nthings.\n\n- more\n" = "Tally counts things.")

let public_summary_test () =
  let root = Filename.temp_file "private-project-" "" in
  Sys.remove root;
  Proc.mkdir_p (Filename.concat root ".p8");
  Proc.write_file (Filename.concat root ".p8/schematic.json") schematic_text;
  ignore (Proc.run "git" [ "-C"; root; "init"; "-q" ]);
  let project = Result.get_ok (Project.load root) in
  let outside = Filename.temp_file "private-external-" "" in
  Sys.remove outside;
  let run option =
    let context = { Registry.project; option; flag = (fun _ -> false) } in
    ((Option.get (Registry.find "book")).make context).run []
  in
  let ordinary = run (fun _ -> None) in
  let external_output = run (fun name -> if name = "book-dir" then Some outside else None) in
  check "BOK-19 published summaries omit default and external output paths"
    (ordinary.summary = "6 chapters" && external_output.summary = ordinary.summary
    && Sys.file_exists (Filename.concat root ".p8/book/00-index.md")
    && Sys.file_exists (Filename.concat outside "00-index.md"));
  ignore (Proc.run "rm" [ "-rf"; root; outside ])

let () =
  public_summary_test ();
  book_tests ();
  whole_book_tests ();
  finish ()
