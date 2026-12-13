(* Listening to the board: what is for whom, and one message from a second clone to the first through a bare origin. *)
open P8core
open Support

let event text = Option.get (Git.event_of_body text)

let wanted_tests () =
  let for_ names text = Watch.wanted names (event text) in
  check "WCH-1 a message is for a name it was sent to, or for all, and never for the one who wrote it"
    (for_ [ "ida"; "coordinator" ] {|{"kind":"steer","agent":"sup","to":"coordinator"}|} && for_ [ "ida" ] {|{"kind":"note","agent":"sup","to":"all"}|}
    && not (for_ [ "ida" ] {|{"kind":"note","agent":"sup","to":"joe"}|} || for_ [ "ida" ] {|{"kind":"claim","agent":"sup"}|} || for_ [ "ida" ] {|{"kind":"note","agent":"ida","to":"all"}|}));
  let sup = {|{"kind":"note","agent":"supervisor","to":"Toby"}|} and loose = {|{"kind":"note","agent":"joe"}|} in
  check "WCH-6 the coordinator gets what the supervisor writes to any name, and a note sent to nobody, and no other listener does"
    (for_ [ "ida"; "coordinator" ] sup && for_ [ "ida"; "coordinator" ] loose && not (for_ [ "ida" ] sup || for_ [ "ida" ] loose)
    && not (for_ [ "ida"; "coordinator" ] {|{"kind":"claim","agent":"joe"}|}));
  check "WCH-2 a receipt wakes nobody, so two listeners never answer each other" (not (for_ [ "ida" ] {|{"kind":"seen","agent":"joe","to":"ida"}|}));
  check "a message is one line whatever its text holds"
    (Watch.line (event {|{"t":3661,"kind":"note","agent":"sup","to":"ida","card":"c","text":"one\ntwo\u001b"}|}) = "01:01:01 note from sup to ida on c: one two ")

let run dir args =
  let r = Proc.run "git" ([ "-C"; dir; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args) in
  if r.code <> 0 then failwith (String.concat " " args ^ ": " ^ r.err);
  String.trim r.out

(* What p8 say does on another machine: one commit on the board, pushed. *)
let say dir text =
  run dir [ "fetch"; "-q"; "origin"; "refs/heads/p8-board" ] |> ignore;
  let body = Printf.sprintf {|{"t":1,"kind":"note","project":"shop","agent":"sup","to":"ida","text":"%s"}|} text in
  let made = run dir [ "commit-tree"; "FETCH_HEAD^{tree}"; "-p"; "FETCH_HEAD"; "-m"; "shop: sup"; "-m"; body ] in
  run dir [ "push"; "-q"; "origin"; made ^ ":refs/heads/p8-board" ] |> ignore

let wake_tests () =
  let top = Filename.temp_file "p8b-watch" "" in
  Sys.remove top;
  let origin = top ^ "/origin" and here = top ^ "/here" and phone = top ^ "/phone" in
  List.iter Proc.mkdir_p [ origin; here ^ "/.p8"; phone ];
  List.iter (fun (dir, how) -> run dir ("init" :: "-q" :: how) |> ignore) [ (origin, [ "--bare" ]); (here, []); (phone, []) ];
  List.iter (fun dir -> run dir [ "remote"; "add"; "origin"; origin ] |> ignore) [ here; phone ];
  Proc.write_file (here ^ "/.p8/schematic.json") schematic_text;
  let first = run here [ "commit-tree"; run here [ "write-tree" ]; "-m"; "board" ] in
  run here [ "push"; "-q"; "origin"; first ^ ":refs/heads/p8-board" ] |> ignore;
  let listener () = Result.get_ok (Watch.start (Result.get_ok (Project.load here)) ~names:"ida") in
  let heard = ref [] in
  let look () = heard := []; let n = Watch.look (listener ()) (fun l -> heard := l :: !heard) in (n, List.rev !heard) in
  check "the first look marks the place and hands over nothing" (look () = (Ok 0, []));
  say phone "one"; say phone "two";
  check "WCH-3 what was written from another clone while nobody listened is handed over at the next look, once, the oldest first"
    (look () = (Ok 2, [ "00:00:01 note from sup to ida: one"; "00:00:01 note from sup to ida: two" ]) && look () = (Ok 0, []));
  let log = run origin [ "log"; "--format=%an|%s"; "-2"; "p8-board" ] in
  check "WCH-4 whoever wrote it finds a receipt on the board at origin" (log = "ida|shop: ida: ida has your message: two\nida|shop: ida: ida has your message: one");
  say phone "three";
  (try ignore (Watch.look (listener ()) (fun _ -> raise Exit)) with Exit -> ());
  check "WCH-5 a message that was cut off while it was handed over comes again" (look () = (Ok 1, [ "00:00:01 note from sup to ida: three" ]));
  ignore (Proc.run "rm" [ "-rf"; top ])

let () =
  Unix.putenv "P8_OFFLINE" ""; (* the release sets it, and the origin of these tests is a folder *)
  wanted_tests ();
  wake_tests ();
  finish ()
