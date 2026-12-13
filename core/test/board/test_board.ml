(* Writing the board from OCaml: the shape of an event, the guard, the compare-and-swap of a card, sync through a
   bare origin, and the state file left alone. Every repository is a scratch one. *)
open P8core
open Support

let run dir args =
  let r = Proc.run "git" ([ "-C"; dir; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args) in
  if r.code <> 0 then failwith (String.concat " " args ^ ": " ^ r.err);
  String.trim r.out

(* A bare origin and two clones of it, with the project's state file on the board of the first. *)
let scratch () =
  let top = Filename.temp_file "p8b-board" "" in
  Sys.remove top;
  let origin = top ^ "/origin" and a = top ^ "/a" and b = top ^ "/b" in
  List.iter Proc.mkdir_p [ origin; a; b ];
  run origin [ "init"; "-q"; "--bare" ] |> ignore;
  List.iter (fun d -> run d [ "init"; "-q" ] |> ignore; run d [ "remote"; "add"; "origin"; origin ] |> ignore) [ a; b ];
  (top, origin, a, b)

let note ?(text = "") agent say : Board.message =
  { author = agent; body = Event_types.Note { agent; text; to_ = None; card = None }; say }

(* A card of the global type, as the tools write one. *)
let card ?owner ?(status = Card_types.Open) ?(surface = [ "m" ]) id : Card_types.card =
  { id; module_ = "m"; title = id; accept = None; owner; status; surface; extended = None; handed_back = None; closed_by = None;
    opened_for = None; resumed = None; waits_on = None; waits_why = None; box = None; do_ = None; rule = None;
    no_commit = None }
let ok r = match r with Ok v -> v | Error e -> failwith e

let shape_tests a =
  let m = { Board.author = "Ida"; say = "Ida: café"; body = Event_types.Note { agent = "Ida"; text = "café \"x\""; to_ = Some "all"; card = None } } in
  ignore (ok (Board.record a ~project:"shop" m));
  let raw = (Proc.run "git" [ "-C"; a; "cat-file"; "commit"; "refs/heads/p8-board" ]).out in
  let body = List.nth (String.split_on_char '\n' (run a [ "log"; "-1"; "--format=%B"; "p8-board" ])) 2 in
  let typed = Result.bind (Jx.parse body) Event_types.event_of_json in
  check "BRD-1 an event is one commit whose subject is <project>: <words> and whose body is one line of sorted JSON"
    (run a [ "log"; "-1"; "--format=%s|%an|%ae|%cn"; "p8-board" ] = "shop: Ida: café|Ida|Ida@p8.local|Ida"
    && has "\n\nshop: Ida: café\n\n" raw && has (body ^ "\n") raw
    && has {|{"agent": "Ida", "kind": "note", "project": "shop", "t": |} body
    && has {|"text": "caf\u00e9 \"x\"", "to": "all"}|} body
    && Result.map (fun e -> Board_json.line (Event_types.event_to_json e)) typed = Ok body)

(* Two cards with one module in their surface are claimed at the same moment, each guarded over the tip it lands on. *)
let guard_tests a =
  List.iter (fun id -> ignore (ok (Board.write_card a ~project:"shop" ~blob:None (card id) (note "p8" (id ^ " opened"))))) [ "x"; "y" ];
  let before = run a [ "rev-parse"; "p8-board" ] in
  let held_elsewhere id tip =
    List.exists (fun c -> Jx.str c "id" <> id && Jx.str_opt c "status" = Some "doing") (ok (Board.cards_at a ~project:"shop" tip))
  in
  let claim id =
    let blob = fst (Option.get (ok (Board.read_card a ~project:"shop" id))) in
    let mine = card id ~owner:id ~status:Doing in
    match Unix.fork () with
    | 0 ->
        let guard tip = not (held_elsewhere id tip) in
        let won = Board.write_card ~guard a ~project:"shop" ~blob:(Some blob) mine (note id (id ^ " claimed")) in
        Unix._exit (match won with Ok true -> 0 | Ok false -> 1 | Error _ -> 2)
    | pid -> pid
  in
  let codes = List.map (fun pid -> snd (Unix.waitpid [] pid)) (List.map claim [ "x"; "y" ]) in
  let doing = List.filter (fun c -> Jx.str_opt c "status" = Some "doing") (ok (Board.cards_at a ~project:"shop" (Some (run a [ "rev-parse"; "p8-board" ])))) in
  check "BRD-7 a write is guarded over the tip it lands on: of two cards taking one module at once one wins, and the refused one writes nothing"
    (List.sort compare codes = [ Unix.WEXITED 0; Unix.WEXITED 1 ] && List.length doing = 1
    && run a [ "rev-list"; "--count"; before ^ "..p8-board" ] = "1")

(* Two processes read the same card and race to write it: the compare-and-swap lets exactly one through. *)
let race_tests a =
  ignore (ok (Board.write_card a ~project:"shop" ~blob:None (card "c") (note "p8" "card c opened")));
  let blob = fst (Option.get (ok (Board.read_card a ~project:"shop" "c"))) in
  let claim who =
    match Unix.fork () with
    | 0 ->
        let mine = card "c" ~owner:who ~status:Doing in
        let won = Board.write_card a ~project:"shop" ~blob:(Some blob) mine (note who (who ^ " claimed c")) in
        Unix._exit (if won = Ok true then 0 else 1)
    | pid -> pid
  in
  let pids = List.map claim [ "Ida"; "Joe" ] in
  let wins = List.filter (fun pid -> snd (Unix.waitpid [] pid) = Unix.WEXITED 0) pids in
  let owner = (snd (Option.get (ok (Board.read_card a ~project:"shop" "c")))).owner in
  check "BRD-3 of two writers racing on one card read from the same blob, exactly one wins and the card is its"
    (List.length wins = 1 && (owner = Some "Ida" || owner = Some "Joe"))

(* A nested project writes from its own folder: Git answers there with paths cut to that folder unless told otherwise. *)
let state_tests a =
  ignore (ok (Board.record ~files:[ { Board.path = "shop/state.json"; contents = "{\"cards\": 7}\n" } ] a ~project:"shop" (note "p8" "state")));
  let state = run a [ "rev-parse"; "p8-board:shop/state.json" ] and card = run a [ "rev-parse"; "p8-board:shop/cards/c.json" ] in
  Proc.mkdir_p (a ^ "/shop/sub");
  ignore (ok (Board.record (a ^ "/shop/sub") ~project:"sub" (note "Ida" "after")));
  check "BRD-6 an event leaves every file it does not change as its parent holds it, wherever in the repository it is written from, and touches no index or working file"
    (run a [ "rev-parse"; "p8-board:shop/state.json" ] = state && run a [ "rev-parse"; "p8-board:shop/cards/c.json" ] = card
    && run a [ "status"; "--porcelain" ] = "" && not (Sys.file_exists (a ^ "/.git/index")))

(* The tree edit alone: values in, values out, no repository. *)
let edit_tests () =
  let file name hash = { Board_tree.name; kind = Board_tree.Blob Board_tree.Regular; hash } in
  let held = [ file "state.json" "s"; { Board_tree.name = "cards"; kind = Board_tree.Tree; hash = "t" }; file "a.md" "m"; file "b" "f" ] in
  let put path hash = { Board_tree.path; change = Board_tree.Put hash } in
  let edits = [ put "cards/c.json" "1"; { path = "state.json"; change = Board_tree.Remove }; put "z.json" "2"; put "b/inner" "3";
                { path = "gone"; change = Board_tree.Remove }; put "cards/d.json" "4" ] in
  let l = Board_tree.level held edits in
  let folder (f : Board_tree.folder) = (f.name, f.was, List.map (fun (e : Board_tree.edit) -> e.path) f.edits) in
  check "BRD-8 a tree edit puts and removes the files it names in a folder, keeps every other entry, and hands each folder a change reaches its old tree and the changes inside it"
    (l.entries = [ file "a.md" "m"; file "z.json" "2" ]
    && List.map folder l.folders = [ ("b", None, [ "inner" ]); ("cards", Some "t", [ "c.json"; "d.json" ]) ])

(* A folder that is no repository: every read fails, and failing must not look like a board nobody holds. *)
let failure_tests top =
  let gone = top ^ "/no-repository" in
  let failed r = match r with Error _ -> true | Ok _ -> false in
  check "BRD-9 a board Git cannot read is an error, never an empty board: cards, flashes and a write each say what failed"
    (failed (Board.cards_at gone ~project:"shop" (Some "p8-board")) && failed (Board.latest_flashes gone ~project:"shop")
    && failed (Board.record gone ~project:"shop" (note "Ida" "lost")))

let sync_tests origin a b =
  ignore (ok (Board.sync a));
  ignore (ok (Board.sync b));
  let blob = fst (Option.get (ok (Board.read_card b ~project:"shop" "c"))) in
  let take dir who = ok (Board.write_card dir ~project:"shop" ~blob:(Some blob) (card "c" ~owner:who) (note who (who ^ " took c"))) in
  let first = take a "Ann" and second = take b "Bob" in
  ignore (ok (Board.record b ~project:"shop" (note "Bob" "Bob was here")));
  ignore (ok (Board.sync a));
  let dropped = ok (Board.sync b) in
  let subjects = run origin [ "log"; "--format=%s"; "-3"; "p8-board" ] in
  check "BRD-4 sync replays on origin's board the events only this clone has, dropping one whose card changed there"
    (first && second && dropped = [ "shop: Bob took c" ] && subjects = "shop: Bob was here\nshop: Ann took c\nsub: after"
    && run b [ "rev-parse"; "p8-board" ] = run origin [ "rev-parse"; "p8-board" ])

let () =
  Unix.putenv "P8_OFFLINE" "";
  let top, origin, a, b = scratch () in
  shape_tests a;
  guard_tests a;
  race_tests a;
  edit_tests ();
  state_tests a;
  failure_tests top;
  sync_tests origin a b;
  ignore (Proc.run "rm" [ "-rf"; top ]);
  finish ()
