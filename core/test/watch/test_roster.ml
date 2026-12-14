(* Every agent in its one state: what the record of one moment says of each, and the lines made of it. *)
open P8core
open Support

let run dir args = match Proc.run "git" ([ "-C"; dir; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args) with Ok p -> String.trim p.out | Error f -> failwith (Proc.failure_line f)

(* A project with nothing on its board, where a card may wait five minutes and an agent may be quiet for ten. *)
let project use =
  let top = Filename.temp_file "p8b-roster" "" in
  Sys.remove top;
  Proc.mkdir_p (top ^ "/.p8");
  run top [ "init"; "-q" ] |> ignore;
  Proc.write_file (top ^ "/.p8/schematic.json") schematic_text;
  Proc.write_file (top ^ "/.p8/config.json") {|{"flow": {"card_minutes": 5, "quiet_minutes": 10}}|};
  use top (Result.get_ok (Project.load top));
  ignore (Proc.run "rm" [ "-rf"; top ])

(* Times are in minutes, and now is minute 100. *)
let event t kind agent rest = Result.get_ok (Git.parse_event (Printf.sprintf {|{"t":%.1f,"project":"shop","kind":"%s","agent":"%s"%s}|} (60. *. t) kind agent rest))
let on t kind agent card = event t kind agent (Printf.sprintf {|,"card":"%s"|} card)
let named t agent role was = event t "roster" agent (Printf.sprintf {|,"role":"%s","at":"local","text":"x"%s|} role (if was = "" then "" else Printf.sprintf {|,"was":"%s"|} was))
let card ?(files = "[]") id owner = Result.get_ok (Result.bind (Jx.parse (Printf.sprintf {|{"id":"%s","module":"m","title":"t","owner":"%s","status":"doing","surface":[],"files":%s}|} id owner files)) Card_types.card_of_json)
let flash t agent card = { Flash_types.t = 60. *. t; agent; card; step = 2; of_ = 4; note = "half way"; doing = None; said = None }

let at project ?(flashes = []) events cards =
  let m = { Moment.project; now = 6000.; at = None; changed = []; cards; events; flashes; worked = [] } in
  (m, Roster.read m (Needs.judged ~events ~cards ~takes:[] []))

let states (_, (r : Roster.t)) = List.map (fun (a : Roster.agent) -> (a.name, a.state)) r.agents
let said (_, r) = List.map fst (Roster.lines r)

let waiting_tests p =
  let refused = event 98. "occupied" "ida" {|,"card":"a","holder":"joe","path":"x.py"|} in
  let both = [ card "a" "ida"; card ~files:{|["x.py"]|} "b" "joe" ] and claims = [ on 90. "claim" "ida" "a"; on 99. "claim" "joe" "b" ] in
  let ida events cards = List.assoc "ida" (states (at p events cards)) in
  check "STATE-7 an agent is blocked on a file it was refused while another card holds it, and no longer once it is free"
    (ida (claims @ [ refused ]) both = Blocked && ida (claims @ [ refused ]) [ card "a" "ida"; card "b" "joe" ] = Working);
  let early = event 92. "occupied" "ida" {|,"card":"a","holder":"joe","path":"x.py"|} in
  check "STATE-7 nor after it was granted another, which it works on, also when it is quiet since"
    (ida (claims @ [ early ]) both = Blocked && ida (claims @ [ early; event 93. "lease" "ida" {|,"card":"a","files":["y.py"]|} ]) both = Working);
  let need t = event t "need" "ida" {|,"path":"z.py","why":"w","card":null,"holder":null|} in
  check "STATE-7 a need blocks while it is the last heard of the agent, and one from before its claim never does"
    (ida (claims @ [ need 99. ]) both = Blocked && ida [ on 70. "claim" "ida" "a"; need 99. ] both = Blocked && ida (claims @ [ need 98.; on 99. "put" "ida" "a" ]) both = Working && ida (need 89. :: claims) both = Working);
  let quiet = at p [ on 90. "claim" "ida" "a"; need 93. ] [ card "a" "ida" ] in
  check "STATE-4 one that named what it waits on and fell silent is blocked inside flow.quiet_minutes, and then stopped"
    (states quiet = [ ("ida", Blocked) ] && said quiet = [ "ida is blocked on a (module m), 10.0 minutes in hand, no flash yet. Blocked: its need on z.py is unanswered" ]
    && states (at p [ on 80. "claim" "ida" "a"; need 89. ] [ card "a" "ida" ]) = [ ("ida", Stopped) ])

let silence_tests p =
  let m, r = at p [ on 93. "claim" "ida" "a" ] [ card "a" "ida"; card "b" "old" ] in
  check "STATE-4 a silence past flow.card_minutes is said with its minutes, and is a fault line" (
    states (m, r) = [ ("ida", Working); ("old", Stopped) ]
    && List.hd (said (m, r)) = "ida is working on a (module m), 7.0 minutes in hand, no flash yet. No sign for 7.0 minutes"
    && (match Standing.no_sign m r.hands with
       | [ a; b ] -> has "the card a is in the hands of ida, with no sign from ida for 7 minutes, past the 5" a && has "no sign from old for any minutes" b
       | _ -> false));
  check "STATE-4 an agent with two cards works while it is heard from on one"
    (states (at p [ on 70. "claim" "ida" "a"; on 99. "claim" "ida" "b" ] [ card "a" "ida"; card "b" "ida" ]) = [ ("ida", Working) ]);
  let stopped = at p ~flashes:[ flash 85. "ida" "a" ] [ on 80. "claim" "ida" "a" ] [ card "a" "ida" ] in
  check "STATE-4 one that stopped is quoted" (said stopped = [ "ida has stopped on a (module m), 20.0 minutes in hand. No sign for 15.0 minutes. The last it said: step 2 of 4, half way" ])

let name_tests p =
  let events = [ named 1. "sup" "coordinator" ""; named 2. "ida" "builder" ""; named 95. "Bo" "" "ida"; on 96. "claim" "ida" "a" ] in
  let held = at p events [ card "a" "ida" ] in
  check "ROST-2 a renamed agent is one, with its role, its place and the card in its old name"
    (states held = [ ("Bo", Working); ("sup", Stopped) ] && List.hd (said held) = "Bo (was ida; builder, local) is working on a (module m), 4.0 minutes in hand, no flash yet");
  let free = at p ~flashes:[ flash 98. "sup" "x" ] (events @ [ on 97. "done" "ida" "a"; on 60. "done" "joe" "c" ]) [] in
  check "STATE-4 with no card in hand a builder is finished once its last card closed, and a coordinator works while it is heard from"
    (states free = [ ("Bo", Finished); ("sup", Working) ]
    && said free = [ "Bo (was ida; builder, local) just finished a, 3.0 minutes ago"; "sup (coordinator, local) is working, with no card in hand. Last sign 2.0 minutes ago" ]);
  check "STATE-4 those that finished longer ago share one line, and one that never announced itself is gone from it"
    (said (at p [ named 1. "ida" "builder" ""; on 50. "done" "ida" "a"; on 60. "done" "joe" "c" ] []) = [ "finished earlier: ida (builder, local)" ])

let minutes_tests p =
  let run t agent card secs = event t "verified" agent (Printf.sprintf {|,"card":%s,"secs":%d|} card secs) in
  let events = [ event 80. "open" "sup" {|,"card":"a"|}; run 85. "ida" "null" 600; on 90. "claim" "ida" "a"; run 92. "ida" {|"a"|} 60; run 93. "ida" "null" 30; run 94. "joe" "null" 600;
      event 99. "commit" "ida" {|,"card":"a","waited":30.0|} ] in
  let _, r = at p events [ card "a" "ida" ] in
  check "the minutes of a card are its wait for an agent, the runs made on it and the rest of its time in hand"
    (List.map snd (Roster.lines r) = [ Some "  a: in hand 10.0 = staffed 10.0 + machine 2.0 + worked 8.0 minutes" ])

let flash_tests top p =
  let write text = match Proc.run ~stdin:text "git" [ "-C"; top; "hash-object"; "-w"; "--stdin" ] with Ok o -> String.trim o.out | Error f -> failwith (Proc.failure_line f) in
  let tree line = match Proc.run ~stdin:(line ^ "\n") "git" [ "-C"; top; "mktree" ] with Ok o -> String.trim o.out | Error f -> failwith (Proc.failure_line f) in
  let folder = tree (Printf.sprintf "100644 blob %s\tsup.json" (write {|{"t":5.0,"agent":"sup","card":"x","step":1,"of":2,"note":""}|})) in
  run top [ "update-ref"; "refs/heads/p8-now"; run top [ "commit-tree"; tree (Printf.sprintf "040000 tree %s\tshop" folder); "-m"; "now" ] ] |> ignore;
  check "a moment holds the flashes also when no card is in hand, since a coordinator is heard from by them"
    (match Moment.read p ~at:None ~changed:[] ~event:None ~worked:[] with Ok m -> List.map (fun (f : Flash_types.flash) -> f.agent) m.flashes = [ "sup" ] | Error _ -> false)

let () =
  project (fun top p -> waiting_tests p; silence_tests p; name_tests p; minutes_tests p; flash_tests top p);
  finish ()
