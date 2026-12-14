(* A scenario file read once at the edge, and a refusal read for who holds and until when. *)
open P8core
open Support

let source =
  "scenario S9 a test\ntier push\nmodules store,orders\ncard c1 store,orders\ntext t1\ndef build() -> object:\n    return object()\nend\n"
  ^ "at 0 Ada claim c1\nat 2m Ada write c1 demo/store/_impl/__init__.py t1\nat 3m Bo kill put c1 150\nat 4m Coor cut c2 store,orders\n"
  ^ "expect landed Ada 1\nexpect redone-at-most Ada 0\n"

let () =
  match Scenario.parse source with
  | Error e -> check ("SCN-1: a scenario parses: " ^ e) false
  | Ok s ->
      check "SCN-1: the header is read" (s.id = "S9" && s.tier = Scenario.Push && s.modules = [ "store"; "orders" ]);
      check "SCN-1: a card names its surface" (s.cards = [ { Scenario.id = "c1"; surface = [ "store"; "orders" ] } ]);
      check "SCN-1: agents in the order they act" (Scenario.agents s = [ "Ada"; "Bo"; "Coor" ]);
      check "SCN-1: a text is kept as written, with its indentation"
        (match (List.nth s.steps 1).verb with Write { text; _ } -> text = "def build() -> object:\n    return object()\n" | _ -> false);
      check "SCN-1: minutes are scenario seconds" ((List.nth s.steps 1).at = 120.);
      check "SCN-1: a kill names its command and when"
        ((List.nth s.steps 2).verb = Kill { during = During_put; card = "c1"; after_ms = 150 });
      check "SCN-1: a cut names the card it draws and the surface it draws it with"
        ((List.nth s.steps 3).verb = Cut { card = "c2"; surface = [ "store"; "orders" ] });
      check "SCN-1: an expectation of work redone names its agent and its count"
        (List.mem (Scenario.Redone_at_most { agent = "Ada"; commits = 0 }) s.expects)

let () =
  check "SCN-1: a line the file does not know is named by its number"
    (match Scenario.parse "scenario S1 x\nmodules a\nat 0 Ada fly\n" with Error e -> has "line 3" e | Ok _ -> false);
  check "SCN-1: a cut with no surface is named by its line number"
    (match Scenario.parse "scenario S1 x\nmodules a\nat 0 Coor cut c1 ,\n" with Error e -> has "line 3" e | Ok _ -> false);
  check "SCN-1: a text used before it is written is refused"
    (Result.is_error (Scenario.parse "scenario S1 x\nmodules a\nat 0 Ada write c1 p t9\n"));
  check "SCN-3: a derived line names the file and the whole command that rebuilds it"
    (match Scenario.parse "scenario S8 x\nmodules gen\nderived demo/gen/t.py python3 -c 'x y'\nat 0 Ada claim c1\n" with
     | Ok s -> s.derived = [ { Scenario.path = "demo/gen/t.py"; command = "python3 -c 'x y'" } ]
     | Error _ -> false)

(* Every file of the catalogue reads, so a scenario that names a step the parser does not know never reaches the trunk. *)
let () =
  let dir = "../../scenarios" in
  let files = List.filter (fun f -> Filename.check_suffix f ".scn") (Array.to_list (Sys.readdir dir)) in
  check "SCN-1: the catalogue holds the 27 scenarios of the decision and the round it did not cover" (List.length files = 28);
  List.iter
    (fun f ->
      let text = In_channel.with_open_bin (Filename.concat dir f) In_channel.input_all in
      check ("SCN-1: " ^ f ^ " reads") (match Scenario.parse text with Ok _ -> true | Error e -> print_endline e; false))
    (List.sort compare files)

let refusal =
  "occupied: the module store is held by Ada on card c1, last heard from 0 minutes ago. A module has one holder at a time. Its lease runs out in 25 minutes, at 18:03 UTC: ask again then, not before."

let () =
  check "SCN-2: a refusal names its holder" (Scenario_verdict.holder_of refusal = Some "Ada");
  check "SCN-2: a refusal says when the lease runs out" (Scenario_verdict.minutes_left refusal = Some 25.);
  check "SCN-2: an ask refused with status 3 is a refusal, to be asked again then"
    (Scenario_verdict.judge (Claim "c2") { code = Exited 3; output = refusal } = Refused { holder = Some "Ada"; retry_in = Some 1500. });
  check "SCN-2: a landing that found origin moved is done again"
    (Scenario_verdict.judge Land { code = Exited 1; output = " ! [rejected] main -> main (fetch first)" } = Trunk_moved);
  finish ()
