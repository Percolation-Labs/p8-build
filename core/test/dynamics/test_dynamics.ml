(* The declared sequences against event lists built by hand, as the board recorded them on 13 Dec 2026. *)
open P8core
open Support

(* An event as a board commit carries it in its body. *)
let event fields t = Result.get_ok (Git.parse_event (Printf.sprintf {|{%s, "project": "p8-build", "t": %.3f}|} fields t))

let t0 = 1797141000.
let at minutes = t0 +. (minutes *. 60.)
let joss k extra m = event (Printf.sprintf {|"agent": "Joss", "card": "one-count", "kind": %S%s|} k extra) (at m)
let claim = joss "claim" "" 0.
let put m = joss "put" {|, "files": 1, "secs": 0.1|} m
let verified m = joss "verified" {|, "commit": "6158722", "secs": 1.0, "summary": "ok", "tree": "a"|} m
let commit m = joss "commit" {|, "commit": "6158722", "files": 1, "waited": 0.1|} m
let done_ m = joss "done" "" m

let refused m =
  event {|"agent": "Mona", "card": "a-clause", "granted": false, "holder": "Joss", "kind": "extend", "module": "ci", "other": "one-count", "why": "w"|} (at m)

let taken m =
  event {|"agent": "Mona", "by": "Mona", "card": "one-count", "held_by": "Joss", "kind": "handed_back", "note": null, "of": null, "silent_minutes": 30.0, "step": null, "why": "w"|} (at m)

let check_all events = Dynamics.check ~term_minutes:25 Dynamics.declared events
let of_seq title (r : Dynamics.report) = List.filter (fun (i : Dynamics.instance) -> i.sequence = title) r.instances
let verdicts title events = List.map (fun (i : Dynamics.instance) -> i.verdict) (of_seq title (check_all events))
let life = Dynamics.lifecycle.title
let lease = Dynamics.handover.title

let () =
  check "DYN-2 a claim, a put, a verified commit and a done fit the card lifecycle, and a card still in hand is running"
    (verdicts life [ claim; put 1.; verified 2.; commit 2.; done_ 3. ] = [ Dynamics.Fits "done" ]
    && verdicts life [ claim; put 1. ] = [ Dynamics.Running "put" ]);
  check "DYN-2 a done with no verified before it escapes at the done with its time and agent, and one with no claim as unopened"
    (verdicts life [ claim; put 1.; done_ 3. ]
     = [ Dynamics.Escaped { at = at 3.; actor = "Joss"; escape = Too_early { step = "done"; needs = "verified" } } ]
    && verdicts life [ done_ 3. ] = [ Dynamics.Escaped { at = at 3.; actor = "Joss"; escape = Unopened "done" } ]);
  let silent = [ claim; put 1.; verified 2.; commit 2. ] in
  check "DYN-2 an ask refused after the holder was silent past the term escapes: the lease had run out (Mona and Joss)"
    (verdicts lease (silent @ [ refused 302. ])
    = [ Dynamics.Escaped { at = at 302.; actor = "Mona"; escape = Lease_had_run_out { step = "ask refused"; quiet = 300. } } ]);
  check "DYN-2 an ask refused inside the term and a take-over after it fit the lease handover"
    (verdicts lease (silent @ [ refused 10.; taken 40. ]) = [ Dynamics.Fits "taken over" ]
    && verdicts life (silent @ [ taken 40. ]) = [ Dynamics.Fits "handed back" ]);
  check "DYN-2 a take-over inside the term escapes: the lease still ran"
    (verdicts lease (silent @ [ taken 12. ])
    = [ Dynamics.Escaped { at = at 12.; actor = "Mona"; escape = Lease_still_ran { step = "taken over"; quiet = Some 10. } } ]);
  let closed m =
    event {|"agent": "Vale", "by": "Vale", "card": "one-count", "held_by": "Joss", "kind": "done", "silent_minutes": 30.0, "why": "w"|} (at m) in
  let file m = event {|"agent": "Vale", "card": "one-count", "holder": "Joss", "kind": "occupied", "path": "ci/run.sh", "wanted": "a-lease"|} (at m) in
  check "DYN-4 a refused open of a file and a card closed for its silent holder by the next asker fit the lease handover and the card lifecycle"
    (verdicts lease (silent @ [ file 10.; closed 40. ]) = [ Dynamics.Fits "taken over" ] && verdicts life (silent @ [ closed 40. ]) = [ Dynamics.Fits "done" ]);
  let r = check_all [ claim; event {|"agent": "Joss", "kind": "free text"|} (at 1.) ] in
  check "DYN-2 an event the global type refuses is reported as unread, never taken for one that did not happen"
    (List.length r.unread = 1);
  finish ()
