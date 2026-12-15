(* The verdict of the tool's verifier on one commit, until the core verifies on its own (Verifying). *)
type t = { failure : string option; detail : string; secs : float; summary : string }

let verified ~tool ~root ?(agent = "p8") ?card ?(tier = "commit") ?(since = "") head =
  let script = "import sys, json, dataclasses; sys.path.insert(0, sys.argv[1]); from p8lib.delivery.verifying import verified as v; "
               ^ "print(); print(json.dumps(dataclasses.asdict(v(sys.argv[2], sys.argv[3], sys.argv[4] or None, tier=sys.argv[5], since=sys.argv[6] or None))))" in
  let words = [ "-c"; "cd \"$1\" && shift && exec python3 -c \"$@\""; "sh"; root; script; Filename.concat tool "tools"; agent; head; Option.value card ~default:""; tier; since ] in
  let said = match Proc.run "sh" words with Ok o -> o.out | Error f -> f.printed.out in
  let body, last = match List.rev (String.split_on_char '\n' (String.trim said)) with l :: rest -> (String.concat "\n" (List.rev rest), l) | [] -> ("", "") in
  print_string body;
  match Jx.parse last with
  | Ok j -> { failure = Jx.str_opt j "failure"; detail = Jx.str j "detail"; secs = Option.value (Jx.float_opt j "secs") ~default:0.; summary = Jx.str j "summary" }
  | Error _ -> { failure = Some "the content could not be verified"; detail = said; secs = 0.; summary = "" }
