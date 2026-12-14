(* Listening to the board: what is for whom, and messages and idle cards from a second clone to the first through a bare origin. *)
open P8core
open Support

let event text = Result.get_ok (Result.bind (Jx.parse text) Event_types.event_of_json)

let wanted_tests () =
  let for_ names text = Watch.wanted names (event text) in
  check "WCH-1 a message is for a name it was sent to, or for all, and never for the one who wrote it"
    (for_ [ "ida"; "coordinator" ] {|{"project":"shop","t":0,"kind":"steer","agent":"sup","to":"coordinator","text":"x"}|} && for_ [ "ida" ] {|{"project":"shop","t":0,"kind":"note","agent":"sup","to":"all","text":"x"}|}
    && not (for_ [ "ida" ] {|{"project":"shop","t":0,"kind":"note","agent":"sup","to":"joe","text":"x"}|} || for_ [ "ida" ] {|{"project":"shop","t":0,"kind":"claim","agent":"sup","card":"c"}|} || for_ [ "ida" ] {|{"project":"shop","t":0,"kind":"note","agent":"ida","to":"all","text":"x"}|}));
  let sup = {|{"project":"shop","t":0,"kind":"note","agent":"supervisor","to":"Toby","text":"x"}|} and loose = {|{"project":"shop","t":0,"kind":"note","agent":"joe","text":"x"}|} in
  check "WCH-6 the coordinator gets what the supervisor writes to any name, and a note sent to nobody, and no other listener does"
    (for_ [ "ida"; "coordinator" ] sup && for_ [ "ida"; "coordinator" ] loose && not (for_ [ "ida" ] sup || for_ [ "ida" ] loose)
    && not (for_ [ "ida"; "coordinator" ] {|{"project":"shop","t":0,"kind":"claim","agent":"joe","card":"c"}|}));
  check "WCH-2 a receipt wakes nobody, so two listeners never answer each other" (not (for_ [ "ida" ] {|{"project":"shop","t":0,"kind":"seen","agent":"joe","to":"ida","text":"x"}|}));
  check "a message is one line whatever its text holds"
    (Watch.line (event {|{"project":"shop","t":3661,"kind":"note","agent":"sup","to":"ida","card":"c","text":"one\ntwo\u001b"}|}) = "01:01:01 note from sup to ida on c: one two ")

(* What a command a test needs to have worked printed on its output stream; a failure stops the test naming it. *)
let worked (r : (Proc.output, Proc.failure) result) : string =
  match r with Ok printed -> printed.out | Error f -> failwith (Proc.failure_line f)

let run dir args = String.trim (worked (Proc.run "git" ([ "-C"; dir; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args)))

(* What p8 say does on another machine: one commit on the board, pushed. *)
let say ?(subject = "shop: sup") dir text =
  run dir [ "fetch"; "-q"; "origin"; "refs/heads/p8-board" ] |> ignore;
  let body = Printf.sprintf {|{"t":1,"kind":"note","project":"shop","agent":"sup","to":"ida","text":"%s"}|} text in
  let made = run dir [ "commit-tree"; "FETCH_HEAD^{tree}"; "-p"; "FETCH_HEAD"; "-m"; subject; "-m"; body ] in
  run dir [ "push"; "-q"; "origin"; made ^ ":refs/heads/p8-board" ] |> ignore

(* Two clones with a bare origin between them, and a board on it. *)
let clones use =
  let top = Filename.temp_file "p8b-watch" "" in
  Sys.remove top;
  let origin = top ^ "/origin" and here = top ^ "/here" and phone = top ^ "/phone" in
  List.iter Proc.mkdir_p [ origin; here ^ "/.p8"; phone ];
  List.iter (fun (dir, how) -> run dir ("init" :: "-q" :: how) |> ignore) [ (origin, [ "--bare" ]); (here, []); (phone, []) ];
  List.iter (fun dir -> run dir [ "remote"; "add"; "origin"; origin ] |> ignore) [ here; phone ];
  Proc.write_file (here ^ "/.p8/schematic.json") schematic_text;
  let first = run here [ "commit-tree"; run here [ "write-tree" ]; "-m"; "board" ] in
  run here [ "push"; "-q"; "origin"; first ^ ":refs/heads/p8-board" ] |> ignore;
  use origin here phone;
  ignore (Proc.run "rm" [ "-rf"; top ])

let wake_tests origin here phone =
  let listener () = Result.get_ok (Watch.start (Result.get_ok (Project.load here)) ~names:"ida") in
  let heard = ref [] in
  let look () = heard := []; let n = Watch.look (listener ()) (fun l -> heard := l :: !heard) in (n, List.rev !heard) in
  check "the first look marks the place and hands over nothing" (look () = (Ok 0, []));
  say phone "one"; say phone "two";
  check "WCH-3 what was written from another clone while nobody listened is handed over at the next look, once, the oldest first"
    (look () = (Ok 2, [ "00:00:01 note from sup to ida: one"; "00:00:01 note from sup to ida: two" ]) && look () = (Ok 0, []));
  let log = run origin [ "log"; "--format=%an|%s"; "-2"; "p8-board" ] in
  let body = List.nth (String.split_on_char '\n' (run origin [ "log"; "-1"; "--format=%B"; "p8-board" ])) 2 in
  let typed = Result.bind (Jx.parse body) Event_types.event_of_json in
  check "WCH-4 whoever wrote it finds a receipt on the board at origin, an event of the global type in the board's bytes"
    (log = "ida|shop: ida: ida has your message: two\nida|shop: ida: ida has your message: one"
    && Result.map (fun e -> Board_json.line (Event_types.event_to_json e)) typed = Ok body
    && has {|"kind": "seen", "project": "shop", "t": |} body);
  say phone "three";
  (try ignore (Watch.look (listener ()) (fun _ -> raise Exit)) with Exit -> ());
  check "WCH-5 a message that was cut off while it was handed over comes again" (look () = (Ok 1, [ "00:00:01 note from sup to ida: three" ]));
  say phone ~subject:"shop: sup: a list:\n- one\n\n- two" {|a list:\n- one\n\n- two|};
  check "WCH-14 a message of many lines, as a person types on a phone, is handed over like any other, and its receipt is one line"
    (look () = (Ok 1, [ "00:00:01 note from sup to ida: a list: - one  - two" ])
    && run origin [ "log"; "-1"; "--format=%s"; "p8-board" ] = "shop: ida: ida has your message: a list: - one  - two");
  let told = ref [] in
  let coordinator = Result.get_ok (Watch.start (Result.get_ok (Project.load here)) ~names:"joe,coordinator") in
  ignore (Watch.look ~now:1. coordinator ignore);
  run phone [ "fetch"; "-q"; "origin"; "refs/heads/p8-board" ] |> ignore;
  let bare = run phone [ "commit-tree"; "FETCH_HEAD^{tree}"; "-p"; "FETCH_HEAD"; "-m"; "are you there" ] in
  run phone [ "push"; "-q"; "origin"; bare ^ ":refs/heads/p8-board" ] |> ignore;
  ignore (Watch.look ~now:1. coordinator (fun l -> told := l :: !told));
  check "WCH-15 a board commit that holds no event is told to the coordinator by name, and to no other listener"
    (look () = (Ok 0, []) && match !told with [ l ] -> has "holds no event" l && has "are you there" l | _ -> false);
  (* A stand-in for the tool's state-file: it writes the parent it was given and the event it read. *)
  let tool = [ "sh"; "-c"; {|printf '{"parent": "%s", "event": %s}' "$3" "$(cat)"|}; "p8" ] in
  let mark = here ^ "/.git/refs/p8/watch/shop/ida" in
  let place = Proc.read_file mark in
  say phone "kept";
  (* The look fetches as well, and the fetch fails on the broken mark by itself: without this the story is green
     whether the mark is read as an error or as no mark at all. [PHIL-25] *)
  run here [ "fetch"; "-q"; "origin"; "refs/heads/p8-board" ] |> ignore;
  Proc.write_file mark (String.make 40 'a' ^ "\n");
  let unread = look () in
  let untouched = Proc.read_file mark = String.make 40 'a' ^ "\n" in
  Proc.write_file mark place;
  check "WCH-20 a mark that Git cannot read is an error and stays as it is, so no message is passed over in silence"
    ((match unread with Error e, [] -> has "refs/p8/watch/shop/ida" e | _ -> false) && untouched
    && look () = (Ok 1, [ "00:00:01 note from sup to ida: kept" ]));
  say phone "four";
  let before = run origin [ "rev-parse"; "p8-board" ] in
  let n = Watch.look (Result.get_ok (Watch.start ~state_by:tool (Result.get_ok (Project.load here)) ~names:"ida")) ignore in
  let state = run origin [ "show"; "p8-board:shop/state.json" ] in
  check "WCH-12 a receipt carries the state file the tool's state-file writes for it, as every other board commit does"
    (n = Ok 1 && has (Printf.sprintf {|"parent": "%s"|} before) state && has {|"kind":"seen"|} (String.concat "" (String.split_on_char ' ' state))
    && run origin [ "rev-parse"; "p8-board^" ] = before)

let card ?(surface = "x") ?(contract = "") id status =
  let held = if contract = "" then "" else Printf.sprintf {|"contract": ["%s"], |} contract in
  Printf.sprintf {|{%s"id": "%s", "module": "m", "owner": null, "status": "%s", "surface": ["%s"], "title": "t"}|} held id status surface

let spell card opened free = { Watch_idle.card; opened; free }

let idle_tests () =
  let free ?(drawn = []) events cards =
    let event (t, kind, card) = Result.get_ok (Git.parse_event (Printf.sprintf {|{"agent":"sup","card":"%s","kind":"%s","project":"shop","t":%d}|} card kind t)) in
    Watch_idle.free ~drawn (List.map event events) (List.map (fun c -> Result.get_ok (Result.bind (Jx.parse c) Card_types.card_of_json)) cards) in
  let names = List.map (fun (s : Watch_idle.spell) -> s.card) in
  let founding = [ "1-brief"; "2-till"; "6-acceptance"; "7-first-cards"; "till" ] in
  check "WCH-21 a card waits for an agent unless a card in play holds a contract it was cut with; sharing a module queues nothing, and of the founding cards only the next one waits"
    (names (free [] [ card "a" "open"; card "b" "open" ~contract:"y"; card "c" "doing" ~contract:"y"; card "g" "open" ~surface:"c"; card "h" "doing" ~surface:"c"; card "d" "parked"; card "e" "waiting"; card "f" "done" ]) = [ "a"; "g" ]
    && names (free ~drawn:founding [] (card "1-brief" "done" :: List.map (fun id -> card id "open") (List.tl founding))) = [ "2-till"; "till" ]);
  let queue = [ (1, "open", "a"); (2, "open", "b"); (3, "claim", "a"); (50, "done", "a"); (60, "note", "a") ] in
  check "WCH-9 a queued card counts from when the last card before it left its holder's hands, and a founding card from when its turn came"
    (free queue [ card "a" "done" ~contract:"y"; card "b" "open" ~contract:"y"; card "c" "open" ] = [ spell "b" 2. 50.; spell "c" 1. 1. ]
    && free (queue @ [ (70, "claim", "b"); (80, "handed_back", "b") ]) [ card "a" "done" ~contract:"y"; card "b" "open" ~contract:"y" ] = [ spell "b" 80. 80. ]
    && free ~drawn:founding [ (1, "open", "1-brief"); (2, "open", "2-till"); (3, "open", "6-acceptance"); (9, "done", "1-brief"); (12, "parked", "2-till") ]
         [ card "1-brief" "done"; card "2-till" "parked"; card "6-acceptance" "open" ] = [ spell "6-acceptance" 3. 12. ]);
  let a = spell "a" 0. 0. and b = spell "b" 0. 240. and c = spell "c" 400. 400. in
  check "WCH-22 once one card is past its minutes, each past half of them is told of with it, and none is told of before that"
    (Watch_idle.told ~now:590. ~limit:10 [ a; b; c ] = ([], [ a; b; c ]) && Watch_idle.told ~now:660. ~limit:10 [ a; b; c ] = ([ a; b ], [ c ])
    && Watch_idle.line ~now:660. ~limit:10 b = "idle: the card b has been free for 7 minutes and open for 11 with nobody on it, soon past the 10 of flow.card_minutes. Put an agent on it, or park it with p8 park b.")

(* What p8 cut, claim and hand-back do on another machine: card files and one event in one commit on the board, pushed. *)
let put dir t kind ?(fields = {|"agent":"sup","card":"a"|}) cards =
  run dir [ "fetch"; "-q"; "origin"; "refs/heads/p8-board" ] |> ignore;
  run dir [ "read-tree"; "FETCH_HEAD" ] |> ignore;
  Proc.mkdir_p (dir ^ "/shop/cards");
  List.iter (fun (id, text) -> Proc.write_file (Printf.sprintf "%s/shop/cards/%s.json" dir id) text; run dir [ "add"; "shop/cards/" ^ id ^ ".json" ] |> ignore) cards;
  let body = Printf.sprintf {|{"t":%d.5,"kind":"%s","project":"shop",%s}|} t kind fields in
  let made = run dir [ "commit-tree"; run dir [ "write-tree" ]; "-p"; "FETCH_HEAD"; "-m"; "shop: sup"; "-m"; body ] in
  run dir [ "push"; "-q"; "origin"; made ^ ":refs/heads/p8-board" ] |> ignore

let idle_wake_tests origin here phone =
  let start names = Result.get_ok (Watch.start (Result.get_ok (Project.load here)) ~names) in
  let heard = ref [] in
  let look ?(who = start "ida,coordinator") minute =
    heard := [];
    let n = Watch.look ~now:(float_of_int (minute * 60) +. 1.) who (fun l -> heard := l :: !heard) in
    if n <> Ok (List.length !heard) then failwith "the count is not what was handed over";
    List.rev !heard in
  let told id minutes = Printf.sprintf "idle: the card %s has been open for %d minutes with nobody on it, past the 10 of flow.card_minutes. Put an agent on it, or park it with p8 park %s." id minutes id in
  let one id status = (id, card id status ~surface:id) in
  put phone 60 "open" [ one "a" "open"; one "b" "open"; ("c", card "c" "doing" ~contract:"c"); ("queued", card "queued" "open" ~contract:"c") ];
  let waits = start "ida,coordinator" and board () = run origin [ "rev-parse"; "p8-board" ] in
  let early = look ~who:waits 10 and before = board () in
  let late = look ~who:waits 11 in
  check "WCH-7 with no message and no move of the board, the coordinator is told in one look of every card open past the minutes, and no other listener is"
    (early = [] && late = [ told "a" 10; told "b" 10 ] && look ~who:(start "joe") 12 = [] && look ~who:(start "joe") 12 = [] && board () = before);
  let again = look ~who:waits 13 @ look 14 in
  put phone 900 "rebox" ~fields:{|"card":"a"|} [ ("a", card "a" "open" ~surface:"more") ];
  let redrawn = look 30 in
  put phone 1800 "claim" [ one "a" "doing" ];
  put phone 1860 "handed_back" ~fields:{|"agent":"sup","card":"a","held_by":"sup","by":"sup","why":"w","silent_minutes":null,"step":null,"of":null,"note":null|} [ one "a" "open" ];
  let back = look 40 in
  (try ignore (Watch.look ~now:2461. (start "ida,coordinator") (fun _ -> raise Exit)) with Exit -> ());
  check "WCH-8 an idle card is told of once, also after a restart and when it is redrawn, and again when it was taken and handed back"
    (again = [] && redrawn = [] && back = [] && look 41 = [ told "a" 10 ] && look 42 = []);
  put phone 2600 "done" ~fields:{|"agent":"sup","card":"c"|} [ ("c", card "c" "done" ~contract:"c") ];
  let freed = look 53 in
  check "WCH-9 a card that was queued is told of only past the minutes from when nothing stood before it, with how long it was free and how long open"
    (freed = [] && look 54 = [ "idle: the card queued has been free for 10 minutes and open for 53 with nobody on it, past the 10 of flow.card_minutes. Put an agent on it, or park it with p8 park queued." ]);
  put phone 2700 "note" ~fields:{|"agent":"sup","words":"t"|} [];
  check "WCH-10 a message of a kind this p8 knows that misses a field or mistypes one is told to the coordinator with why, and to no other listener"
    (look ~who:(start "joe") 46 = [] && match look 46 with [ l ] -> has "unread: a message on the board is not an Event" l && has "text" l | _ -> false);
  let newer = "the board has kinds this p8 doesn't know: lease_of_a_newer_p8; update p8. Events of that kind are skipped." in
  let w = start "ida,coordinator" in
  let lease t = put phone t "lease_of_a_newer_p8" ~fields:{|"agent":"sup","card":"a","files":["x.ml"]|} [] in
  lease 2710; lease 2720;
  put phone 2725 "note" ~fields:{|"agent":"sup","text":"shelf","to":"ida","colour":"red"|} [];
  let first = look ~who:w 46 in
  lease 2730;
  check "WCH-13 an event of a kind this p8 has no case for is skipped and said once a run as a p8 older than the board, and a field it does not know is passed over, never an alarm"
    (first = [ newer; "00:45:25 note from sup to ida: shelf" ] && look ~who:w 46 = [] && look ~who:(start "ida,coordinator") 46 = []);
  put phone 2800 "rebox" ~fields:{|"card":"bad"|} [ ("bad", {|{"id": "bad", "module": "m", "owner": "sup", "status": "doing", "title": "t"}|}) ];
  check "WCH-11 a card that is not a Card stops the read of the idle cards by its id, and is never taken for one that holds nothing"
    (match Watch.look ~now:2900. (start "ida,coordinator") (fun _ -> ()) with
     | Error why -> has "the card bad is not a Card" why && has "surface" why
     | Ok _ -> false)

(* What p8 progress does on another machine: one file on the signal branch, overwritten, and no commit on the board. *)
let flash ?(by_tool = "") dir t note =
  let text = Printf.sprintf {|{"agent":"sup","card":"c","note":"%s","of":5,"step":4,"t":%d.0%s}|} note t by_tool in
  Proc.write_file (dir ^ "/flash.json") text;
  let blob = run dir [ "hash-object"; "-w"; "flash.json" ] in
  run dir [ "read-tree"; "--empty" ] |> ignore;
  run dir [ "update-index"; "--add"; "--cacheinfo"; "100644," ^ blob ^ ",shop/sup.json" ] |> ignore;
  let made = run dir [ "commit-tree"; run dir [ "write-tree" ]; "-m"; "now" ] in
  run dir [ "push"; "-q"; "-f"; "origin"; made ^ ":refs/heads/p8-now" ] |> ignore

let stopped_tests origin here phone =
  let start names = Result.get_ok (Watch.start (Result.get_ok (Project.load here)) ~names) in
  let look ?(who = start "ida,coordinator") minute =
    let heard = ref [] in
    ignore (Result.get_ok (Watch.look ~now:(float_of_int (minute * 60) +. 1.) who (fun l -> heard := l :: !heard)));
    !heard in
  let held = [ ("c", {|{"id": "c", "module": "m", "owner": "sup", "status": "doing", "surface": ["c"], "title": "t"}|}) ] in
  put phone 60 "claim" ~fields:{|"agent":"sup","card":"c"|} held;
  let board () = run origin [ "rev-parse"; "p8-board" ] in
  let before = board () in
  check "WCH-16 an agent that gave no sign on its card past flow.quiet_minutes is told of to the coordinator once, and to no other listener"
    (look 10 = [] && look ~who:(start "joe") 12 = [] && look ~who:(start "joe") 12 = []
    && (match look 12 with [ l ] -> has "stopped: sup on the card c, with no sign for 11 minutes. It left no word why." l && has "p8 hand-back c" l | _ -> false)
    && look 13 = [] && board () = before);
  flash phone 1200 "the put broke the tool";
  put phone 1210 "note" ~fields:{|"agent":"sup","to":"joe","card":"other","text":"of another card"|} [];
  let quiet = look 29 and told = look 32 in
  check "WCH-17 with the silence comes the last thing the agent said of its work, and a flash that moved no board counts as a sign of it"
    (quiet = [] && match told with [ l ] -> has "The last it said: step 4 of 5, the put broke the tool." l | _ -> false);
  put phone 2400 "progress" ~fields:{|"agent":"sup","card":"c","step":4,"of":5,"note":"a long run","minutes":30|} [];
  check "WCH-18 an agent is not told of as stopped while a step it declared still runs" (look 60 = [] && List.length (look 71) = 1);
  put phone 4800 "claim" ~fields:{|"agent":"sup","card":"c"|} [];
  let w = start "ida,coordinator" in
  let awake = look ~who:w 81 in
  let woke = look ~who:w 200 in
  check "WCH-19 after a sleep of this machine every holder first gets its minutes again" (awake = [] && woke = []);
  List.iter (fun m -> ignore (look ~who:w m)) [ 202; 204; 206; 208; 210 ];
  check "WCH-19 and one that stays quiet after it is told of" (List.length (look ~who:w 212) = 1)

let own_words_tests () =
  let words ?flash events =
    let events = List.map (fun (t, body) -> Result.get_ok (Git.parse_event (Printf.sprintf {|{"t":%d,"project":"shop","agent":"sup",%s}|} t body))) events in
    let flashes = Option.to_list (Option.map (fun f -> Result.get_ok (Result.bind (Jx.parse (Printf.sprintf {|{"agent":"sup","card":"c","of":5,"step":2,%s}|} f)) Flash_types.flash_of_json)) flash) in
    Watch_stopped.words { Lease.events; flashes; worked = []; carried = [] } ~holder:"sup" ~card:"c" in
  let claim = (10, {|"kind":"claim","card":"c"|}) and note t card = (t, Printf.sprintf {|"kind":"note","text":"delivered"%s|} card) in
  let old = [ "at work: p8 open"; "verifying a commit"; "delivering a pull request"; "following the trunk"; "waiting for what it was refused"; "p8b build running" ] in
  check "WCH-23 a note the agent wrote since it took the card is its words, and one from before, or of another card, is not"
    (words ~flash:{|"t":15,"note":"built"|} [ claim; note 20 "" ] = Some "delivered" && words [ note 20 {|,"card":"c"|} ] = Some "delivered"
    && words [ note 5 ""; claim; note 20 {|,"card":"d"|} ] = None
    && words [ claim; (20, {|"kind":"need","card":"d","path":"x","why":"y","holder":"joe"|}) ] = Some "it asked for x: y");
  check "WCH-24 what a tool up to 0.0.19 flashed by itself is never the words of an agent"
    (List.for_all (fun o -> words ~flash:(Printf.sprintf {|"t":30,"note":"%s"|} o) [ claim; note 20 "" ] = Some "delivered") old);
  check "WCH-24 a flash the tool wrote keeps the agent's words at the time they were said, so a later note is newer"
    (words ~flash:{|"t":30,"note":"built","said":15,"doing":"following the trunk"|} [ claim ] = Some "step 2 of 5, built"
    && words ~flash:{|"t":30,"note":"built","said":15,"doing":"following the trunk"|} [ claim; note 20 "" ] = Some "delivered"
    && words ~flash:{|"t":30,"note":"","doing":"following the trunk"|} [ claim ] = None)

let finished_tests origin here phone =
  let look minute =
    let heard = ref [] in
    let who = Result.get_ok (Watch.start (Result.get_ok (Project.load here)) ~names:"ida,coordinator") in
    ignore (Result.get_ok (Watch.look ~now:(float_of_int (minute * 60)) who (fun l -> heard := l :: !heard)));
    !heard in
  let held files = [ ("c", Printf.sprintf {|{"id":"c","module":"m","owner":"sup","status":"doing","surface":["c"],"title":"t","files":[%s]}|} files) ] in
  let commit t = put phone t "commit" ~fields:(Printf.sprintf {|"agent":"sup","card":"c","commit":"abc%d","files":1,"waited":0.0|} t) in
  let land_ () =
    let parent = match Proc.run "git" [ "-C"; origin; "rev-parse"; "-q"; "--verify"; "refs/heads/main" ] with Ok p -> [ "-p"; String.trim p.Proc.out ] | Error _ -> [] in
    run phone [ "read-tree"; "--empty" ] |> ignore;
    Proc.write_file (phone ^ "/work") (String.concat "" parent);
    run phone [ "add"; "work" ] |> ignore;
    let made = run phone ([ "commit-tree"; run phone [ "write-tree" ] ] @ parent @ [ "-m"; "m: work"; "-m"; "Card: c" ]) in
    run phone [ "push"; "-q"; "origin"; made ^ ":refs/heads/main" ] |> ignore in
  let says what = function [ l ] -> has what l | _ -> false in
  let finished = "The work is finished: origin's trunk holds its commit, and the card waits to be closed, in a clone that followed the trunk: p8 done c --agent sup" in
  put phone 60 "claim" ~fields:{|"agent":"sup","card":"c"|} (held "");
  commit 120 [];
  let before = look 20 in
  land_ ();
  commit 1800 [];
  let one_of_two = look 50 in
  land_ ();
  put phone 3600 "progress" ~fields:{|"agent":"sup","card":"c","step":1,"of":1,"note":"landed","minutes":1|} [];
  let both = look 80 in
  put phone 6000 "progress" ~fields:{|"agent":"sup","card":"c","step":1,"of":1,"note":"more","minutes":1|} (held {|"x"|});
  check "WCH-25 a stopped agent whose commits are all on origin's trunk and that has no file open is told of as finished work, with the command that closes the card"
    (says "p8 hand-back c" before && says "p8 hand-back c" one_of_two && says finished both && says "p8 hand-back c" (look 120))

let () =
  Unix.putenv "P8_OFFLINE" ""; (* the release sets it, and the origin of these tests is a folder *)
  wanted_tests ();
  clones wake_tests;
  idle_tests ();
  clones idle_wake_tests;
  clones stopped_tests;
  own_words_tests ();
  clones finished_tests;
  finish ()
