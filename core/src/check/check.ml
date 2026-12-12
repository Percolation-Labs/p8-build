(* The pack reports facts. The rules of the check are judged in Contract, once for every language. *)
let run c _ = match Stages.pack c with Error e -> Stage.fail e | Ok pack -> Contract.check c.project pack

let () =
  Registry.register
    { name = "check"; after = [];
      summary = "schematic against code: arrows, interfaces, test cap, quality limits (judged here, from facts the pack reports)";
      options = [ Stages.pack_option ]; flags = []; opt_in = false; raw = None; make = (fun c -> { Stage.name = "check"; gates = true; run = run c }) }
