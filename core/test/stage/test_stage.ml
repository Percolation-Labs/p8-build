(* What a stage is given when it runs. *)
open P8core
open Support

let stage_tests () =
  let stage = { Stage.name = "check"; gates = true; run = (fun _ -> Stage.pass "fine") } in
  check "a stage sees the reports of the stages before it"
    ((Stage.run ~earlier:[ Stage.run stage ] { stage with run = (fun earlier -> Stage.pass (string_of_int (List.length earlier))) }).outcome.summary = "1")

(* A stage that burns processor time, and one that only waits, so the two times can be told apart. *)
let burn () =
  let x = ref 0.0 in
  for i = 1 to 3_000_000 do x := !x +. sqrt (float_of_int i) done;
  !x

let time_tests () =
  let busy = Stage.run { Stage.name = "busy"; gates = false; run = (fun _ -> Stage.pass (string_of_float (burn ()))) } in
  let idle = Stage.run { Stage.name = "idle"; gates = false; run = (fun _ -> ignore (Unix.select [] [] [] 0.30); Stage.pass "waited") } in
  check "STG-1 a stage is timed on the processor as well as the clock, and work on the processor is counted"
    (busy.cpu > 0.005 && busy.cpu <= busy.seconds +. 0.05);
  check "STG-2 time a stage spends waiting is on the clock and not on the processor" (idle.seconds > 0.25 && idle.cpu < 0.25);
  check "STG-3 a skipped stage took no time at all" (let s = Stage.skipped idle.stage "skipped" in s.seconds = 0. && s.cpu = 0.);
  check "STG-4 both times are on the line, in the table and in the words of a build"
    (has "s " (Stage.line busy) && has "c " (Stage.line busy)
    && has "| clock | cpu |" (Stage.markdown [ busy ])
    && Stage.times ~seconds:1.004 ~cpu:0.62 = "1.00s clock, 0.62s cpu")

let () =
  stage_tests ();
  time_tests ();
  finish ()
