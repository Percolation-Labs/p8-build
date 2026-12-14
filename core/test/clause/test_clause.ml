(* Clauses: lines in commit messages, and supersession. *)
open P8core
open Support

let ids cs = List.map (fun (c : Clause.t) -> c.id) cs

let clause_tests () =
  check "a clause line gives id and text"
    (Clause.parse_line "Clause: STK-2: a reservation never exceeds what is available"
    = Some (Clause.Introduces ("STK-2", "a reservation never exceeds what is available")));
  check "text may hold a colon" (Clause.parse_line "Clause: API-1: errors: always a body" = Some (Clause.Introduces ("API-1", "errors: always a body")));
  check "a supersedes line gives the id" (Clause.parse_line "Supersedes: STK-2 " = Some (Clause.Retires "STK-2"));
  check "other lines are not clauses"
    (List.for_all (fun l -> Clause.parse_line l = None) [ ""; "Clauses: STK-1, STK-2"; "  Clause: X-1: indented"; "Card: stock" ]);
  let st =
    Clause.of_commits
      [ ("aaaaaaaaaaaa", "stock: first\n\nClause: STK-1: one\nClause: STK-2: two\nClause: STK-10: ten");
        ("bbbbbbbbbbbb", "stock: second\n\nSupersedes: STK-2\nClause: STK-3: three\nSupersedes: NOPE-9");
        ("cccccccccccc", "stock: third\n\nClause: STK-1: one, said again\nClause: STORY-1: a story") ]
  in
  check "a superseded clause is no longer live, and ids sort by number" (ids st.live = [ "STK-1"; "STK-3"; "STK-10"; "STORY-1" ]);
  check "a superseded clause is kept as dead" (ids st.dead = [ "STK-2" ]);
  check "a clause said again takes the later text and commit"
    (List.exists (fun (c : Clause.t) -> c.id = "STK-1" && c.text = "one, said again" && c.commit = "cccccccc") st.live);
  let again = Clause.of_commits [ ("a", "Clause: X-1: old\nSupersedes: X-1"); ("b", "Clause: X-1: new") ] in
  check "an id can be introduced again after it was superseded" (ids again.live = [ "X-1" ] && ids again.dead = [ "X-1" ]);
  check "CORE-40 a text names an id that stands on its own, whatever is around it, and no part of a longer word"
    (Clause.named_in "With HOLD-8, (P8-25: the rest) x_STK-1 STK-2a stk-3 A-1-2 UTF-8\nSTO-10." = [ "HOLD-8"; "P8-25"; "A-1"; "UTF-8"; "STO-10" ]);
  check "stories are STORY and ACC" (ids (List.filter Clause.is_story st.live) = [ "STORY-1" ] && Clause.prefix "ACC-12" = "ACC")

let () =
  clause_tests ();
  finish ()
