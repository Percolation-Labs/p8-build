(* The trunk: trailers, bisect's answer, what the trace may name, and the record of a build. *)
open P8core
open Support

let nowhere = "/nowhere-there-is-no-repository-here"

let found =
  { Trunk.head = "h"; good = Some "g"; covered = Some 5; broke = true;
    trace = Trunk.Found { commit = "0123456789abcdef"; subject = "stock: x"; card = Some "stock"; agent = Some "Bram" } }

let trunk_tests () =
  check "the card and agent trailers are read from a commit message"
    (Trunk.trailers "stock: x\n\nwords\n\nCard: stock\nAgent: Bram\nClauses: STK-1" = (Some "stock", Some "Bram")
    && Trunk.trailers "design: x" = (None, None));
  check "TRK-1 bisect's first bad commit is read from its report in either stream, when there is no ref to read"
    (let report = "running x\nabc123 is the first bad commit\ncommit abc123\n" in
     Trunk.first_bad report = Some "abc123"
     && Trunk.first_bad "bisect found nothing" = None
     && Trunk.bad_commit nowhere { Proc.code = 0; out = report; err = "" } = Some "abc123"
     && Trunk.bad_commit nowhere { Proc.code = 0; out = ""; err = report } = Some "abc123"
     && Trunk.bad_commit nowhere { Proc.code = 0; out = "bisect found first bad commit"; err = "" } = None);
  (* TRK-3, TRK-4 and TRK-5 join the story that traces a break: the same build, each time the trace could not
     prove what it would have named. A commit nobody could gate is not an innocent commit. *)
  check "TRK-3 a break is traced to its commit, card and agent only where the trace proved them"
    (Trunk.summary found = "5 merges since p8-good, broken by 01234567 stock: x. Card: stock. Agent: Bram"
    && Trunk.summary { found with trace = Trunk.Cannot_gate "the gate cannot run here at all: no pack" }
       = "5 merges since p8-good, broken. the gate cannot run here at all: no pack, and this names no commit, no \
          card and no agent"
    && Trunk.summary { found with trace = Trunk.Good_already_red "the gate already fails at 1a2b3c4d" }
       = "5 merges since p8-good, broken. the gate already fails at 1a2b3c4d, and this names no commit, no card \
          and no agent"
    && Trunk.summary { found with trace = Trunk.Undecided [ "aaaaaaaa1" ] }
       = "5 merges since p8-good, broken. 1 commit between p8-good and the head could not be gated, so the break \
          could be in any of them (aaaaaaaa), and this names no commit, no card and no agent");
  check "a build is one event with the merges it covered, whether it broke and what it could not gate"
    (let j = Trunk.to_json ~project:"shop" ~t:1.0 found in
     let undecided = Trunk.to_json ~project:"shop" ~t:1.0 { found with trace = Trunk.Undecided [ "aaaaaaaa1" ] } in
     Jx.str j "kind" = "build" && Jx.int_opt j "covered" = Some 5 && Jx.bool j "broke"
     && Jx.str j "first_bad" = "0123456789abcdef" && Jx.str j "card" = "stock" && Jx.strings j "skipped" = []
     && Jx.str undecided "trace" = "undecided" && Jx.str_opt undecided "first_bad" = None
     && Jx.strings undecided "skipped" = [ "aaaaaaaa1" ]);
  check "TRK-2 a commit Git cannot read is reported unreadable, never as a culprit with an empty subject"
    (let unread = { found with trace = Trunk.Unreadable "deadbeefdeadbeef" } in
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
