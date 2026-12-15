(* The fault lines of the board, and the read of the shared folder they need, over a small project of this test's own. *)
open P8core
open Support

let plan =
  {|{"name":"shop","package":"shop","modules":[
     {"id":"store","name":"Store","layer":"utility","prefix":"STO","homes":["shop/store"]},
     {"id":"stock","name":"Stock","layer":"domain","prefix":"STK","homes":["shop/stock"]}],"arrows":[],"cards":[]}|}

let git dir args = match Proc.run "git" ([ "-C"; dir; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args) with Ok _ -> () | Error f -> failwith (Proc.failure_line f)

(* The project lies in a folder of its repository, so a path Git gives is not yet a path of the project. *)
let project use =
  let top = Filename.temp_file "p8b-faults" "" in
  Sys.remove top;
  let root = top ^ "/my shop" in
  let write path text = Proc.mkdir_p (Filename.dirname (root ^ "/" ^ path)); Proc.write_file (root ^ "/" ^ path) text in
  List.iter (fun (path, text) -> write path text)
    [ (".p8/schematic.json", plan); (".p8/config.json", {|{"flow":{"card_minutes":10},"testing":{"local_budget_secs":90}}|});
      ("shop/store/a.ml", "a"); ("shop/store/old.ml", "a file that moves"); ("shop/stock/b.ml", "b"); ("inner/.p8/schematic.json", plan); ("inner/c.ml", "c") ];
  git top [ "init"; "-q" ]; git top [ "add"; "-A" ]; git top [ "commit"; "-q"; "-m"; "found" ];
  use top write (Result.get_ok (Project.load root));
  ignore (Proc.run "rm" [ "-rf"; top ])

let card text = Result.get_ok (Result.bind (Jx.parse text) Card_types.card_of_json)
let event text = Result.get_ok (Git.parse_event text)
let moment ?(now = 1860.) project cards events = { Moment.project; now; at = None; changed = []; cards = List.map card cards; events = List.map event events; flashes = []; worked = [] }
let need ?path ?taken_by agent t =
  { Needs.id = "n"; key = "k"; agent; path; why = "w"; t; taken_by; card = None; answered_in = None; verdict = None; closed_by = None; reason = None; over = None }
let no_folder = { Folder.edited = []; nested = [] }

let hand = {|{"id":"build-store","module":"store","title":"t","status":"doing","owner":"Ada","surface":["store"],"files":["shop/stock/b.ml"]}|}

let folder_tests top write (p : Project.t) =
  check "a status is read by its NULs: a move is the old path and the new, and a file outside the project is not the project's"
    (Folder.changed ~prefix:"in/" " M in/a b\000R  in/new\000in/old\000?? out/x\000 M in/a b\000" = [ "a b"; "old"; "new" ]);
  let paths fresh = List.map fst (Result.get_ok (Folder.read p ~fresh)).edited in
  check "nothing is edited in a clean folder, and a project inside is nested" (Folder.read p ~fresh:true = Ok { Folder.edited = []; nested = [ "inner" ] });
  write "shop/store/a.ml" "by hand"; write "inner/c.ml" "its own project's"; write "shop/stock/\xc3\xa9 1.ml" "new"; Sys.remove (p.root ^ "/shop/stock/b.ml");
  Proc.write_file (top ^ "/beside.txt") "not the project's";
  check "FLAG-5 a read that need not be fresh is the one kept at the same trunk commit and index" (paths false = []);
  check "a file changed, one that is gone and a new one with a name Git would quote are each edited, and those of a nested project are not"
    (paths true = [ "shop/stock/b.ml"; "shop/store/a.ml"; "shop/stock/\xc3\xa9 1.ml" ] && paths false = paths true);
  let held = (Result.get_ok (Folder.read p ~fresh:false)).edited in
  check "a file that is gone holds nothing, and one that is there is named by its content" (List.map (fun (_, now) -> now = None) held = [ true; false; false ]);
  let name = Option.get (List.assoc "shop/store/a.ml" held) in
  Proc.write_file (p.git_dir ^ "/p8/written.json") (Printf.sprintf {|{"shop/store/a.ml":"%s"}|} name);
  check "what a command of the tool wrote is no edit" (paths true = [ "shop/stock/b.ml"; "shop/stock/\xc3\xa9 1.ml" ]);
  Proc.write_file (p.git_dir ^ "/p8/ground.json") "{";
  check "a kept read that was cut short is not taken, and the folder is read" (List.length (paths false) = 2);
  git top [ "commit"; "-q"; "--allow-empty"; "-m"; "on" ];
  write "shop/store/later.ml" "x";
  check "FLAG-5 once the trunk moved the kept read is not taken" (List.length (paths false) = 3)

let in_place_tests _ _ (p : Project.t) =
  Proc.mkdir_p (p.git_dir ^ "/p8/scratch");
  Proc.write_file (p.git_dir ^ "/p8/scratch/build-store.json") {|{"shop/store/put.ml":{"base":null,"put":"abc"},"shop/store/gone.ml":{"base":"x","put":"gone"}}|};
  let lines edited = Faults.lines (moment p [ hand ] []) { no_folder with edited } [] in
  check "a file that holds what its card last put, or is gone because the card removed it, is finished"
    (lines [ ("shop/store/put.ml", Some "abc"); ("shop/store/gone.ml", None) ] = []);
  check "FLAG-9 files edited in place are one line for each module and holder, the first three by name, and a leased file is its lessee's"
    (lines [ ("shop/store/put.ml", Some "other"); ("shop/store/2", None); ("shop/stock/b.ml", Some "n"); ("shop/store/3", Some "n"); ("shop/store/4", Some "n"); ("shop/stock/z", Some "n"); ("README", Some "n") ]
    = [ "fault line: 1 files of the module none were edited in place in the shared folder and never put: README. Nobody holds it.";
        "fault line: 1 files of the module stock were edited in place in the shared folder and never put: shop/stock/b.ml. Its holder Ada opens them as they stand: p8 open build-store <path>.";
        "fault line: 1 files of the module stock were edited in place in the shared folder and never put: shop/stock/z. Nobody holds it.";
        "fault line: 4 files of the module store were edited in place in the shared folder and never put: shop/store/put.ml, shop/store/2, shop/store/3 and 1 more. Its holder Ada opens them as they stand: p8 open build-store <path>." ])

let claim ?(agent = "Ada") t = Printf.sprintf {|{"t":%f,"kind":"claim","project":"shop","agent":"%s","card":"build-store"}|} t agent
let late minutes = Printf.sprintf "fault line: the card build-store has been in the hands of Ada for %d minutes, past the 10 of flow.card_minutes. Cut it smaller, or record what blocks it with p8 need." minutes

let card_tests _ _ p =
  let lines ?now cards events = Faults.lines (moment ?now p cards events) no_folder [] in
  check "FLAG-2 a card in hand past its minutes is a line, counted from when its agent took it and not from a second claim by the same agent"
    (lines [ hand ] [ claim ~agent:"Bo" 0.; claim 60.; claim 1500. ] = [ late 30 ] && lines ~now:660. [ hand ] [ claim 60. ] = []);
  let resumed = {|{"id":"build-store","module":"store","title":"t","status":"doing","owner":"Ada","surface":["store"],"resumed":600.0}|} in
  check "a card taken up again counts from then" (lines [ resumed ] [ claim 60. ] = [ late 21 ]);
  let waiting on status = Printf.sprintf {|{"id":"w","module":"stock","title":"t","status":"waiting","owner":null,"surface":["stock"],"waits_on":["o"],"waits_why":"%s"}|} on, Printf.sprintf {|{"id":"o","module":"stock","title":"t","status":"%s","owner":null,"surface":["stock"]}|} status in
  let both status = let w, o = waiting "its result" status in lines [ w; o ] [ {|{"t":0,"kind":"open","project":"shop","card":"o"}|} ] in
  check "FLAG-2 an open card nobody took is a line, and so is a card whose wait is over, and a parked card is neither"
    (both "open" = [ "fault line: the card o is open and in nobody's hands. Claim it, or park it on the roadmap with p8 park." ]
    && both "done" = [ "fault line: the card w waited on o and all of them are done. Take it up again: p8 claim w --agent <agent>" ] && both "parked" = [])

let need_tests _ _ p =
  let lines needs = Faults.lines (moment p [ hand ] []) { no_folder with nested = [ "shop/store/own" ] } needs in
  let line what where who minutes = Printf.sprintf "fault line: %s, %s, unclaimed for %d minutes, past the 10 of flow.card_minutes. Asked by %s." what where minutes who in
  check "FLAG-2 the needs nobody took are one line for each file, which says who holds it or where it lies"
    (lines [ need ~path:"shop/store/a.ml" "Cy" 60.; need ~path:"shop/store/a.ml" "Bo" 600.; need ~path:"shop/stock/b.ml" "Cy" 60.; need ~path:"shop/stock/z" "Cy" 60.; need ~path:"shop/store/own/c.ml" "Cy" 60.;
             need ~path:"README" "Cy" 60.; need "Cy" 60.; need ~path:"late" "Cy" 1700.; need ~path:"taken" ~taken_by:"Bo" "Cy" 60. ]
    = [ line "1 need on no named file" "in no module" "Cy" 30;
        line "1 need on README" "in no module" "Cy" 30 ^ " Take it: p8 needs --take README --agent <you>";
        line "1 need on shop/stock/b.ml" "leased by Ada on card build-store" "Cy" 30 ^ " Take it: p8 needs --take shop/stock/b.ml --agent <you>";
        line "1 need on shop/stock/z" "in the module stock, which nobody holds" "Cy" 30 ^ " Take it: p8 needs --take shop/stock/z --agent <you>";
        line "2 needs on shop/store/a.ml" "in the module store, where card build-store (Ada) works" "Bo, Cy" 30 ^ " Take it: p8 needs --take shop/store/a.ml --agent <you>";
        line "1 need on shop/store/own/c.ml" "inside the nested project shop/store/own, whose own board holds it" "Cy" 30 ^ " Take it: p8 needs --take shop/store/own/c.ml --agent <you>" ])

let slow_tests _ _ p =
  let verified secs = Printf.sprintf {|{"t":1,"kind":"verified","project":"shop","agent":"Ada","secs":%f}|} secs in
  let lines events = Faults.lines (moment p [] events) no_folder [] in
  check "FLAG-9 a trunk whose newest verification took more than testing.local_budget_secs is a line, and one that took less again is none"
    (lines [ verified 10.; verified 120.4 ] = [ "fault line: verifying the trunk takes 120s of processor time, past the 90 of testing.local_budget_secs. Cut a card to make the tests faster." ]
    && lines [ verified 120.; verified 90. ] = [] && lines [] = []);
  check "FLAG-5 the folder is read again for a command and after an event that moves it, and for no other"
    (Faults.fresh None && Faults.fresh (Some (event {|{"t":1,"kind":"put","project":"shop"}|})) && not (Faults.fresh (Some (event (verified 1.)))))

let () =
  List.iter project [ folder_tests; in_place_tests; card_tests; need_tests; slow_tests ];
  finish ()
