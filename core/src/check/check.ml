(* Facts and rules are Contract's, once for every language. This stage picks what is judged and how it is said. *)
let answer (c : Registry.context) =
  let pack = c.option "pack" in
  match c.option "caps-in" with
  | None -> Contract.check ?pack c.project
  | Some folder -> Contract.check_caps ?pack c.project ~folder (String.split_on_char '\n' (Option.value (c.option "only") ~default:""))

(* With --plain the lines are the whole output, for a program that reads them and for p8 check, which passes them on. *)
let run (c : Registry.context) _ =
  let plain = c.flag "plain" in
  match answer c with
  | Error why when plain -> Stage.fail ~detail:[ "p8: " ^ why ^ "\n" ] why
  | Error why -> Stage.fail why
  | Ok { violations; notes } ->
      let said = Contract.outcome violations in
      if plain then begin
        List.iter prerr_endline notes;
        { said with detail = List.map (fun line -> line ^ "\n") (if violations = [] then [ said.summary ] else said.detail) }
      end
      else said

let () =
  Registry.register
    { name = "check"; after = [];
      summary = "schematic against code: jurisdiction, arrows, interfaces, crossings, test cap, quality limits, workflows";
      options = [ Stages.pack_option; ("caps-in", "DIR", "check: judge only the caps, of the files named by --only as they are in DIR");
                  ("only", "PATHS", "check: the files --caps-in judges, one on each line") ];
      flags = [ ("plain", "check: print one line for each problem and nothing else") ];
      opt_in = false; raw = Some "plain"; make = (fun c -> { Stage.name = "check"; gates = true; run = run c }) }
