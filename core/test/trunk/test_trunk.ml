(* The trunk: trailers, bisect's answer, and the record of a build. *)
open P8core
open Support

let trunk_tests () =
  check "the card and agent trailers are read from a commit message"
    (Trunk.trailers "stock: x\n\nwords\n\nCard: stock\nAgent: Bram\nClauses: STK-1" = (Some "stock", Some "Bram")
    && Trunk.trailers "design: x" = (None, None));
  check "TRK-1 bisect's first bad commit is read from its report in either stream, when there is no ref to read"
    (let report = "running x\nabc123 is the first bad commit\ncommit abc123\n" in
     let no_ref = "/nowhere-there-is-no-repository-here" in
     Trunk.first_bad report = Some "abc123"
     && Trunk.first_bad "bisect found nothing" = None
     && Trunk.bad_commit no_ref { Proc.code = 0; out = report; err = "" } = Some "abc123"
     && Trunk.bad_commit no_ref { Proc.code = 0; out = ""; err = report } = Some "abc123"
     && Trunk.bad_commit no_ref { Proc.code = 0; out = "bisect found first bad commit"; err = "" } = None);
  let found = { Trunk.head = "h"; good = Some "g"; covered = Some 5; broke = true;
                trace = Trunk.Found { commit = "0123456789abcdef"; subject = "stock: x"; card = Some "stock"; agent = Some "Bram" } } in
  check "a traced break names the commit, the card and the agent"
    (Trunk.summary found = "5 merges since p8-good, broken by 01234567 stock: x. Card: stock. Agent: Bram");
  let j = Trunk.to_json ~project:"shop" ~t:1.0 found in
  check "a build is one event with the merges it covered and whether it broke"
    (Jx.str j "kind" = "build" && Jx.int_opt j "covered" = Some 5 && Jx.bool j "broke" && Jx.str j "first_bad" = "0123456789abcdef" && Jx.str j "card" = "stock");
  check "TRK-2 a commit Git cannot read is reported unreadable, never as a culprit with an empty subject"
    (let nowhere = "/nowhere-there-is-no-repository-here" in
     let unread = { found with trace = Trunk.Unreadable "deadbeefdeadbeef" } in
     Trunk.culprit nowhere "deadbeefdeadbeef" = None
     && Trunk.summary unread
        = "5 merges since p8-good, broken by deadbeef, which Git here cannot read, so no subject, no card and no \
           agent"
     && (let j = Trunk.to_json ~project:"shop" ~t:1.0 unread in
         Jx.str j "trace" = "unreadable" && Jx.str j "first_bad" = "deadbeefdeadbeef" && Jx.str_opt j "subject" = None));
  check "a clean build with no p8-good says so"
    (Trunk.summary { found with good = None; covered = None; broke = false; trace = Trunk.No_good } = "clean. No p8-good branch yet")

let () =
  trunk_tests ();
  finish ()
