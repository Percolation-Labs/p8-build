(* What a stage is given when it runs. *)
open P8core
open Support

let stage_tests () =
  let stage = { Stage.name = "check"; gates = true; run = (fun _ -> Stage.pass "fine") } in
  check "a stage sees the reports of the stages before it"
    ((Stage.run ~earlier:[ Stage.run stage ] { stage with run = (fun earlier -> Stage.pass (string_of_int (List.length earlier))) }).outcome.summary = "1")

let () =
  stage_tests ();
  finish ()
