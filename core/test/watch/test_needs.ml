(* Needs on the record: which are answered, and which nobody waits for any more. *)
open P8core
open Support

let event t body = Result.get_ok (Git.parse_event (Printf.sprintf {|{"t":%d,"project":"shop",%s}|} t body))
let by agent kind card t = event t (Printf.sprintf {|"kind":"%s","agent":"%s","card":"%s"|} kind agent card)
let need ?(agent = "ida") t = event t (Printf.sprintf {|"kind":"need","agent":"%s","path":"src/a.py","why":"one more field","card":"theirs"|} agent)
let lease agent path t = event t (Printf.sprintf {|"kind":"lease","agent":"%s","card":"mine","files":["%s"]|} agent path)
let card id status = Result.get_ok (Result.bind (Jx.parse (Printf.sprintf {|{"id":"%s","module":"m","title":"t","owner":"ida","status":"%s","surface":[]}|} id status)) Card_types.card_of_json)
let judge ?(takes = []) ?(given = []) events cards = Needs.judged ~events ~cards ~takes given

let over_tests () =
  let claim = by "ida" "claim" "mine" 1 in
  let waits events cards = List.map Needs.unclaimed (judge events cards) in
  check "WCH-28 a need waits for nobody once who asked opened the file, and not when another did or it opened another file"
    (waits [ claim; need 2; lease "ida" "src/a.py" 3 ] [ card "mine" "doing" ] = [ false ]
    && waits [ claim; need 2; lease "joe" "src/a.py" 3; lease "ida" "src/b.py" 4 ] [ card "mine" "doing" ] = [ true ]
    && waits [ claim; lease "ida" "src/a.py" 2; need 3 ] [ card "mine" "doing" ] = [ true ]);
  let two = [ claim; by "ida" "claim" "more" 1; need 2 ] in
  check "WCH-28 and once every card it had in hand when it asked is done or parked, whatever it holds since"
    (waits two [ card "mine" "done"; card "more" "parked" ] = [ false ] && waits two [ card "mine" "done"; card "more" "doing" ] = [ true ]
    && waits [ claim; by "ida" "done" "mine" 2; need 3 ] [ card "mine" "done" ] = [ true ]);
  match judge [ claim; need 2 ] [ card "mine" "done" ] with
  | [ n ] -> check "WCH-28 it stays on the record with the reason" (Needs.state n = "waits for nobody: its card mine is done" && not (Needs.settled n))
  | _ -> check "WCH-28 it stays on the record with the reason" false

let answer_tests () =
  let takes = [ Result.get_ok (Jx.parse {|{"path":"src/a.py","taken":{"2.0|ida":{"by":"joe","card":"c"},"3.0|ida":{"by":"joe","card":"c"},"4.0|ida":{"by":"joe","card":"c"}}}|}) ] in
  let events = [ need 2; need 3; need 4 ] in
  let ids = List.map (fun (n : Needs.t) -> n.id) (judge events []) in
  let lines at text = Needs.answers_of ~commit:"abc" ~author:"joe" ~at ~card:"c" text in
  let said given = List.map (fun (n : Needs.t) -> n.verdict) (judge ~takes ~given events []) in
  check "a line that names a need answers that one, and a line that names none the oldest one left"
    (said (lines 9. (Printf.sprintf "x\n\nAnswers: ida (%s): the field: refused, too wide\nAnswers: ida: the rest: taken in" (List.nth ids 1))) = [ Some "taken in"; Some "refused"; None ]);
  check "a line older than a need, or on another card, answers nothing"
    (said (lines 1. "Answers: ida: x: taken in" @ Needs.answers_of ~commit:"abc" ~author:"joe" ~at:9. ~card:"d" "Answers: ida: x: taken in") = [ None; None; None ])

let () =
  over_tests ();
  answer_tests ();
  finish ()
