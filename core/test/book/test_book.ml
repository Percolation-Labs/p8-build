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
  check "BOK-1 an extra chapter is in the book and in its index" (List.length book = 5 && has "[Decisions](04-decisions.md)" (body "00-index.md"));
  check "BOK-3 the decisions chapter holds the decisions of the commits" (has "No patterns" (body "04-decisions.md"));
  check "BOK-2 the book of a project leaves out the clauses of the others"
    (has "STK-1" (body "02-clauses.md") && has "ZZ-1" (body "02-clauses.md") && not (has "YY-1" (body "02-clauses.md")))

let () =
  book_tests ();
  whole_book_tests ();
  finish ()
