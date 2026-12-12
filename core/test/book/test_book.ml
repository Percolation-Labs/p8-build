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

let () =
  book_tests ();
  finish ()
