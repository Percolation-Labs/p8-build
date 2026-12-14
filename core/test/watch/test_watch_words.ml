(* Listening to the board: what is for whom, how it is printed, and which words are an agent's own. *)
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

let () =
  wanted_tests ();
  own_words_tests ();
  finish ()
