(* Writing the board from OCaml: the shape of an event, the guard, the compare-and-swap of a card, sync through a
   bare origin, and the state file left alone. Every repository is a scratch one. *)
open P8core
open Support

(* What a command a test needs to have worked printed on its output stream; a failure stops the test naming it. *)
let worked (r : (Proc.output, Proc.failure) result) : string =
  match r with Ok printed -> printed.out | Error f -> failwith (Proc.failure_line f)

let run dir args = String.trim (worked (Proc.run "git" ([ "-C"; dir; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args)))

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
    no_commit = None; files = None; contract = None }
let ok r = match r with Ok v -> v | Error e -> failwith e

let shape_tests a =
  let m = { Board.author = "Ida"; say = "Ida: café"; body = Event_types.Note { agent = "Ida"; text = "café \"x\""; to_ = Some "all"; card = None } } in
  ignore (ok (Board.record a ~project:"shop" m));
  let raw = worked (Proc.run "git" [ "-C"; a; "cat-file"; "commit"; "refs/heads/p8-board" ]) in
  let body = List.nth (String.split_on_char '\n' (run a [ "log"; "-1"; "--format=%B"; "p8-board" ])) 2 in
  let typed = Result.bind (Jx.parse body) Event_types.event_of_json in
  check "BRD-1 an event is one commit whose subject is <project>: <words> and whose body is one line of sorted JSON"
    (run a [ "log"; "-1"; "--format=%s|%an|%ae|%cn"; "p8-board" ] = "shop: Ida: café|Ida|Ida@p8.local|Ida"
    && has "\n\nshop: Ida: café\n\n" raw && has (body ^ "\n") raw
    && has {|{"agent": "Ida", "kind": "note", "project": "shop", "t": |} body
    && has {|"text": "caf\u00e9 \"x\"", "to": "all"}|} body
    && Result.map (fun e -> Board_json.line (Event_types.event_to_json e)) typed = Ok body);
  check "BRD-14 a float is written as Python writes it, a negative zero too"
    (Board_json.line (`List [ `Float (-0.); `Float 0.; `Float 1797290717.514; `Float 1e16; `Float (-2.5) ]) = "[-0.0, 0.0, 1797290717.514, 1e+16, -2.5]")

(* Two cards with one module in their surface are claimed at the same moment, each guarded over the tip it lands on. *)
let guard_tests a =
  List.iter (fun id -> ignore (ok (Board.write_card a ~project:"shop" ~blob:None (card id) (note "p8" (id ^ " opened"))))) [ "x"; "y" ];
  let before = run a [ "rev-parse"; "p8-board" ] in
  let held_elsewhere id tip =
    List.exists (fun (c : Card_types.card) -> c.id <> id && c.status = Doing) (ok (Board.cards_at a ~project:"shop" tip))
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
  let doing = List.filter (fun (c : Card_types.card) -> c.status = Doing) (ok (Board.cards_at a ~project:"shop" (Some (run a [ "rev-parse"; "p8-board" ])))) in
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

(* A board commit off the branch that holds one card file written by hand, as a card with no surface was written. *)
let planted a text =
  let piped stdin args = String.trim (worked (Proc.run ~stdin "git" ([ "-C"; a ] @ args))) in
  let blob = piped text [ "hash-object"; "-w"; "--stdin" ] in
  let cards = piped ("100644 blob " ^ blob ^ "\tbad.json\n") [ "mktree" ] in
  let shop = piped ("040000 tree " ^ cards ^ "\tcards\n") [ "mktree" ] in
  let top = piped ("040000 tree " ^ shop ^ "\tshop\n") [ "mktree" ] in
  run a [ "commit-tree"; top; "-m"; "planted" ]

(* A folder that is no repository: every read fails, and failing must not look like a board nobody holds. A card that
   is not a Card fails the read of every card, named by its id, and never reads as a card holding nothing. *)
let failure_tests top a =
  let gone = top ^ "/no-repository" in
  let failed r = match r with Error _ -> true | Ok _ -> false in
  let malformed = Board.cards_at a ~project:"shop" (Some (planted a {|{"id": "bad", "module": "m", "status": "doing", "owner": "Ida", "title": "t"}|})) in
  check "BRD-13 a board Git cannot read is an error, never an empty board: cards, flashes and a write each say what failed, and a card that is not a Card is named by its id"
    (failed (Board.cards_at gone ~project:"shop" (Some "p8-board")) && failed (Board.latest_flashes gone ~project:"shop")
    && failed (Board.record gone ~project:"shop" (note "Ida" "lost"))
    && match malformed with Error e -> String.length e > 13 && String.sub e 0 13 = "the card bad:" | Ok _ -> false)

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

(* Git owns object storage and tree encoding; binary contents, names and modes survive that boundary. *)
let store_tests a =
  let big = String.make 70000 'x' ^ "\000\255end" in
  let blob = ok (Board_git.write_blob a "hello\n") and large = ok (Board_git.write_blob a big) in
  let file name hash = { Board_tree.name; kind = Board_tree.Blob Board_tree.Regular; hash } in
  let inner = ok (Board_git.write_tree a [ file "x" blob ]) in
  let odd = { Board_tree.name = "tab\tline\nname"; kind = Board_tree.Blob Board_tree.Executable; hash = blob } in
  let link = { Board_tree.name = "link"; kind = Board_tree.Blob Board_tree.Symlink; hash = blob } in
  let held = [ { Board_tree.name = "b"; kind = Board_tree.Tree; hash = inner }; file "b.json" blob; file "a" large; odd; link ] in
  let tree = ok (Board_git.write_tree a held) in
  let sorted = List.sort (fun (x : Board_tree.entry) y -> compare (x.name ^ "/") (y.name ^ "/")) held in
  let invalid = Board_git.write_tree a [ file "missing" (String.make 40 '1') ] in
  let malformed = Board_store.write a Board_loose.Commit "not a commit" in
  let failed = function Error _ -> true | Ok _ -> false in
  check "BRD-17 Git writes board objects and encodes trees: bytes, names and modes round-trip, invalid objects fail"
    (blob = String.trim (worked (Proc.run "git" [ "-C"; a; "hash-object"; "--stdin" ] ~stdin:"hello\n"))
    && worked (Proc.run "git" [ "-C"; a; "cat-file"; "blob"; large ]) = big
    && ok (Board_git.read_tree a (Some tree)) = sorted && failed invalid && failed malformed
    && run a [ "fsck"; "--no-dangling"; "--connectivity-only" ] = "")

(* Ref lookup follows Git's storage, including worktrees; damaged refs must never look like an empty board. *)
let ref_tests top a =
  let ref = Board_git.board and missing = "refs/heads/absent" in
  let loose = ok (Board_store.named_ref a ref) && not (ok (Board_store.named_ref a missing)) in
  ignore (run a [ "pack-refs"; "--all"; "--prune" ]);
  let packed = ok (Board_store.named_ref a ref) in
  let work = top ^ "/linked" in
  ignore (run a [ "worktree"; "add"; "-q"; "--detach"; work; ref ]);
  let linked = ok (Board_store.named_ref work ref) in
  let path = run a [ "rev-parse"; "--git-path"; ref ] in
  let path = if Filename.is_relative path then Filename.concat a path else path in
  Proc.write_file path (String.make 40 '1' ^ "\n");
  let broken = match Board_store.named_ref a ref with Error _ -> true | Ok _ -> false in
  Sys.remove path;
  check "BRD-18 Git checks exact refs in loose, packed and linked repositories; missing is false and broken is an error"
    (loose && packed && linked && broken)

(* A child process, so this process's one fetch is not counted: [f] in it, its exit status, and what it wrote. *)
let in_child (f : string -> int) : Unix.process_status * string =
  let said = Filename.temp_file "p8b-said" "" in
  match Unix.fork () with
  | 0 -> Unix._exit (f said)
  | pid ->
      let status = snd (Unix.waitpid [] pid) in
      (status, Proc.read_file said)

let synced said dir ?tool () = match Board.sync ?tool dir with Ok _ -> 0 | Error e -> Proc.write_file said e; 1

(* Another sync of the same clone holds the lock on origin's board this instant: tried again, never origin unreached. *)
let lock_tests origin a b =
  let lock = a ^ "/.git/refs/remotes/origin/p8-board.lock" in
  let moved () = ignore (ok (Board.record b ~project:"shop" (note "Bob" "origin moved"))); ignore (ok (Board.sync b)) in
  moved ();
  Proc.write_file lock "";
  let freed = match Unix.fork () with 0 -> Unix.sleepf 0.3; Sys.remove lock; Unix._exit 0 | pid -> pid in
  let status, _ = in_child (fun said -> synced said a ()) in
  ignore (Unix.waitpid [] freed);
  let taken = run a [ "rev-parse"; "p8-board" ] = run origin [ "rev-parse"; "p8-board" ] in
  moved ();
  Proc.write_file lock "";
  let kept, why = in_child (fun said -> synced said a ()) in
  Sys.remove lock;
  check "BRD-11 a sync that finds origin's board locked by another sync of the clone tries again and takes origin's board; a lock kept past its tries is said to be one, never an unreachable origin"
    (status = Unix.WEXITED 0 && taken && Board_reach.is_lock_lost "error: cannot lock ref 'x'"
    && kept = Unix.WEXITED 1 && has "lock" why && not (has "could not reach origin" why))

(* One fetch for a process, and a push of the board that leaves out the hook only when it is the tool's own guard. *)
let reach_tests a =
  let trace = Filename.temp_file "p8b-trace" "" in
  let twice, _ = in_child (fun said -> Unix.putenv "GIT_TRACE" trace; ignore (synced said a ()); synced said a ()) in
  let fetches = List.filter (fun l -> has "built-in: git fetch" l) (String.split_on_char '\n' (Proc.read_file trace)) in
  let hook = a ^ "/.git/hooks/pre-push" in
  Proc.mkdir_p (Filename.dirname hook);
  Proc.write_file hook (Board_reach.guard_hook ~entry:"/nowhere/p8.py");
  Unix.chmod hook 0o755;
  ignore (ok (Board.record a ~project:"shop" (note "Ann" "past the guard")));
  let guard, _ = in_child (fun said -> synced said a ~tool:"/nowhere/p8.py" ()) in
  ignore (ok (Board.record a ~project:"shop" (note "Ann" "held by a hook")));
  let other, _ = in_child (fun said -> synced said a ~tool:"/elsewhere/p8.py" ()) in
  Sys.remove hook;
  check "BRD-12 a process fetches origin once, and a push of the board leaves out the pre-push hook only when it is the asking tool's guard"
    (twice = Unix.WEXITED 0 && List.length fetches = 1 && guard = Unix.WEXITED 0 && other = Unix.WEXITED 1)

(* Git reads included configuration; removing that include must be visible to the next query. *)
let origin_tests top =
  let dir = top ^ "/config" and included = top ^ "/remote.conf" in
  Proc.mkdir_p dir;
  ignore (run dir [ "init"; "-q" ]);
  let absent = not (Board_reach.has_origin dir) in
  Proc.write_file included "[remote \"origin\"]\n\turl = \"../origin\"\n";
  ignore (run dir [ "config"; "include.path"; included ]);
  let found = Board_reach.has_origin dir in
  Unix.putenv "P8_OFFLINE" "1";
  let offline = not (Board_reach.has_origin dir) in
  Unix.putenv "P8_OFFLINE" "";
  ignore (run dir [ "config"; "--unset"; "include.path" ]);
  check "BRD-19 Git resolves origin configuration and P8 retains offline behavior"
    (absent && found && offline && not (Board_reach.has_origin dir))

let () =
  Unix.putenv "P8_OFFLINE" "";
  let top, origin, a, b = scratch () in
  shape_tests a;
  guard_tests a;
  race_tests a;
  edit_tests ();
  state_tests a;
  failure_tests top a;
  sync_tests origin a b;
  store_tests a;
  lock_tests origin a b;
  reach_tests a;
  ref_tests top a;
  origin_tests top;
  ignore (Proc.run "rm" [ "-rf"; top ]);
  finish ()
