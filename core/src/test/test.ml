let run c _ =
  Stages.with_pack c "test" (fun j ->
      let n k = Option.value (Jx.int_opt j k) ~default:0 in
      let summary = Printf.sprintf "%d passed, %d failed, %d skipped" (n "passed") (n "failed" + n "errors") (n "skipped") in
      if Jx.bool j "ok" then Stage.pass summary else Stage.fail ~detail:(Jx.strings j "failures" @ Jx.strings j "tail") summary)

let () =
  Registry.register
    { name = "test"; after = [ "check" ]; summary = "run the tests (language pack)"; options = [ Stages.pack_option ]; flags = []; opt_in = false; raw = None;
      make = (fun c -> { Stage.name = "test"; gates = true; run = run c }) }
