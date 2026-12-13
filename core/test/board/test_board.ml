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

let note ?card ?(fields = []) agent say : Board.message = { kind = "note"; agent = Some agent; card; fields; say }
let ok r = match r with Ok v -> v | Error e -> failwith e

let shape_tests a =
  let m = note "Ida" "Ida: café" ~fields:[ ("text", `String "café \"x\""); ("n", `Float 2.5); ("to", `String "all") ] in
  ignore (ok (Board.record a ~project:"shop" m));
  let raw = (Proc.run "git" [ "-C"; a; "cat-file"; "commit"; "refs/heads/p8-board" ]).out in
  let body = List.nth (String.split_on_char '\n' (run a [ "log"; "-1"; "--format=%B"; "p8-board" ])) 2 in
  let e = Option.get (Git.event_of_body body) in
  check "BRD-1 an event is one commit whose subject is <project>: <words> and whose body is one line of sorted JSON"
    (run a [ "log"; "-1"; "--format=%s|%an|%ae|%cn"; "p8-board" ] = "shop: Ida: café|Ida|Ida@p8.local|Ida"
    && has "\n\nshop: Ida: café\n\n" raw && has (body ^ "\n") raw
    && has {|{"agent": "Ida", "kind": "note", "n": 2.5, "project": "shop", "t": |} body
    && has {|"text": "caf\u00e9 \"x\"", "to": "all"}|} body
    && e.kind = "note" && Jx.str e.json "project" = "shop")

let guard_tests a =
  let before = run a [ "rev-parse"; "p8-board" ] in
  let seen = ref None in
  let refused = ok (Board.record ~guard:(fun t -> seen := t; false) a ~project:"shop" (note "Ida" "refused")) in
  check "BRD-2 a guard is asked about the tip the event would go on, and a refusal writes nothing"
    ((not refused) && !seen = Some before && run a [ "rev-parse"; "p8-board" ] = before)

(* Two processes read the same card and race to write it: the compare-and-swap lets exactly one through. *)
let race_tests a =
  let card = `Assoc [ ("id", `String "c"); ("status", `String "open") ] in
  ignore (ok (Board.write_card a ~project:"shop" ~card:"c" ~blob:None card (note "p8" "card c opened")));
  let blob = fst (Option.get (Board.read_card a ~project:"shop" "c")) in
  let claim who =
    match Unix.fork () with
    | 0 ->
        let mine = `Assoc [ ("id", `String "c"); ("owner", `String who); ("status", `String "doing") ] in
        let won = Board.write_card a ~project:"shop" ~card:"c" ~blob:(Some blob) mine (note who (who ^ " claimed c")) in
        Unix._exit (if won = Ok true then 0 else 1)
    | pid -> pid
  in
  let pids = List.map claim [ "Ida"; "Joe" ] in
  let wins = List.filter (fun pid -> snd (Unix.waitpid [] pid) = Unix.WEXITED 0) pids in
  let owner = Jx.str (snd (Option.get (Board.read_card a ~project:"shop" "c"))) "owner" in
  check "BRD-3 of two writers racing on one card read from the same blob, exactly one wins and the card is its"
    (List.length wins = 1 && (owner = "Ida" || owner = "Joe"))

(* A nested project writes from its own folder: Git answers there with paths cut to that folder unless told otherwise. *)
let state_tests a =
  ignore (ok (Board.record ~files:[ ("shop/state.json", "{\"cards\": 7}\n") ] a ~project:"shop" (note "p8" "state")));
  let state = run a [ "rev-parse"; "p8-board:shop/state.json" ] and card = run a [ "rev-parse"; "p8-board:shop/cards/c.json" ] in
  Proc.mkdir_p (a ^ "/shop/sub");
  ignore (ok (Board.record (a ^ "/shop/sub") ~project:"sub" (note "Ida" "after")));
  check "BRD-6 an event leaves every file it does not change as its parent holds it, wherever in the repository it is written from, and touches no index or working file"
    (run a [ "rev-parse"; "p8-board:shop/state.json" ] = state && run a [ "rev-parse"; "p8-board:shop/cards/c.json" ] = card
    && run a [ "status"; "--porcelain" ] = "" && not (Sys.file_exists (a ^ "/.git/index")))

let sync_tests origin a b =
  ignore (ok (Board.sync a));
  ignore (ok (Board.sync b));
  let blob = fst (Option.get (Board.read_card b ~project:"shop" "c")) in
  let take dir who = ok (Board.write_card dir ~project:"shop" ~card:"c" ~blob:(Some blob) (`Assoc [ ("owner", `String who) ]) (note who (who ^ " took c"))) in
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
  state_tests a;
  sync_tests origin a b;
  ignore (Proc.run "rm" [ "-rf"; top ]);
  finish ()
