(* What a stage is given when it runs. *)
open P8core
open Support

let stage_tests () =
  let stage = { Stage.name = "check"; gates = true; run = (fun _ -> Stage.pass "fine") } in
  check "a stage sees the reports of the stages before it"
    ((Stage.run ~earlier:[ Stage.run stage ] { stage with run = (fun earlier -> Stage.pass (string_of_int (List.length earlier))) }).outcome.summary = "1")

(* The processor clock ticks in whole units, and how big one is differs by platform: a tick is 1/100 of a second on
   darwin-arm64 and finer on Linux. Nothing below assumes a size. The busy stage works until the clock has moved by
   two ticks of the coarsest we know of, so one tick of quantisation cannot swallow the reading, and each check
   states the relation the clause is about rather than a number a fast or a coarse machine would undercut. *)
let tick = Stage.tick

(* Work until the processor clock reads [target], or until the wall clock says to give up. The clock is read every
   few thousand turns, because reading it is itself a call into the system. *)
let burn_until target =
  let x = ref 0.0 and i = ref 0 and giveup = Unix.gettimeofday () +. 10.0 in
  let unfinished () = Stage.processor () < target && Unix.gettimeofday () < giveup in
  while unfinished () do
    for _ = 1 to 20_000 do
      incr i;
      x := !x +. sqrt (float_of_int !i)
    done
  done;
  !x

let time_tests () =
  let work _ = Stage.pass (string_of_float (burn_until (Stage.processor () +. (2. *. tick)))) in
  let busy = Stage.run { Stage.name = "busy"; gates = false; run = work } in
  let idle = Stage.run { Stage.name = "idle"; gates = false; run = (fun _ -> ignore (Unix.select [] [] [] 0.30); Stage.pass "waited") } in
  check "STG-1 work on the processor is counted, and a stage never reads as more processor time than clock time"
    (busy.cpu >= tick && busy.cpu <= busy.seconds +. tick);
  check "STG-2 time a stage spends waiting is on the clock and not on the processor"
    (idle.seconds > 0.25 && idle.cpu *. 2. < idle.seconds);
  check "STG-3 a skipped stage took no time at all" (let s = Stage.skipped idle.stage "skipped" in s.seconds = 0. && s.cpu = 0.);
  check "STG-5 processor time under one tick reads as less than a tick, and a stage that did not run as none"
    (Stage.cpu_word ~ran:true 0.004 = "<0.01c" && Stage.cpu_word ~ran:true 0.62 = "0.62c" && Stage.cpu_word ~ran:false 0. = "0.00c"
    && Stage.times ~seconds:0.004 ~cpu:0.0 = "0.00s clock, <0.01s cpu"
    && has "<0.01c" (Stage.line { busy with cpu = 0.; seconds = 0.5 })
    && has "| 0.00 | 0.00 |" (Stage.markdown [ Stage.skipped busy.stage "skipped" ]));
  check "STG-4 both times are on the line, in the table and in the words of a build"
    (has "s " (Stage.line busy) && has "c " (Stage.line busy)
    && has "| clock | cpu |" (Stage.markdown [ busy ])
    && Stage.times ~seconds:1.004 ~cpu:0.62 = "1.00s clock, 0.62s cpu")

let () =
  stage_tests ();
  time_tests ();
  finish ()
