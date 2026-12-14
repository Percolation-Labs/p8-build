(* Reading the log and the board's events. No Git is run. *)
open P8core
open Support

let git_tests () =
  let log = "abc\x1fStock\x1f100\x1fstock: one\n\nClause: STK-1: one\n\x1e\ndef\x1fp8\x1f200\x1fshop: x\n\n{\"kind\": \"claim\", \"t\": 1.5, \"agent\": \"Stock\", \"card\": \"stock\", \"project\": \"shop\"}\n\x1e\n" in
  let commits = Result.value (Git.parse_log log) ~default:[] in
  check "a log is split into commits, and a commit with no time it can read is an error"
    (List.map (fun (c : Git.commit) -> (c.sha, c.author, c.time)) commits = [ ("abc", "Stock", 100.); ("def", "p8", 200.) ]
    && Result.is_error (Git.parse_log "abc\x1fStock\x1fsoon\x1fone\n\x1e\n"));
  (match Git.parse_event "{\"kind\": \"claim\", \"t\": 1.5, \"agent\": \"Stock\", \"card\": \"stock\"}\n" with
  | Ok e -> check "a board event is read from a commit body" (e.kind = Git.Claim && e.t = 1.5 && e.agent = Some "Stock" && e.card = Some "stock")
  | Error m -> check ("a board event is read from a commit body: " ^ m) false);
  check "GIT-7 an event is found under words of any number of lines, blank ones and a brace among them"
    (Result.map (fun (e : Git.event) -> e.agent) (Git.parse_event "shop: sup: one\n- two\n\n{three\n\n{\"kind\": \"note\", \"t\": 1, \"agent\": \"sup\"}\n") = Ok (Some "sup"));
  let refused body = Result.is_error (Git.parse_event body) in
  check "a body that is not an event, or an event with no kind or no time, is refused"
    (refused "just words" && refused "{broken" && refused {|{"t": 1}|} && refused {|{"kind": "claim"}|})

let kind_tests () =
  let kinds = [ Git.Claim; Done; Commit; Need; Take; Occupied; Test; Check; Unowned_dirty; Open; Setting; Pr; Break_found;
                Follow; Decision; Note; Steer; Progress; Parked; Handed_back; Taken_back; Extend; Rebox; Verified; Retro;
                Put; Put_refused; In_place; Accepted; Seen; Other "roster" ] in
  let kind word = Result.map (fun (e : Git.event) -> e.kind) (Git.parse_event (Printf.sprintf {|{"kind": "%s", "t": 1}|} word)) in
  check "GIT-5 an event's kind is one of the kinds the board records, and a kind the core does not know is kept with its word"
    (kind "put_refused" = Ok Git.Put_refused && kind "roster" = Ok (Git.Other "roster")
    && List.sort compare Git.kinds = List.sort compare (List.filter (fun k -> k <> Git.Other "roster") kinds)
    && List.for_all (fun k -> Git.kind_of_string (Git.kind_name k) = k) kinds)

let tracked_tests () =
  let roots = Git.roots_of_listing ".p8/schematic.json\nexamples/shop/.p8/schematic.json\nexamples/shop/schematic.json\n\n" in
  check "GIT-1 every tracked schematic names a project by its folder, the root as the empty string" (roots = [ ""; "examples/shop" ]);
  let touched = Git.parse_touched "\x1eaaa\n\ncore/a.ml\nREADME.md\n\x1ebbb\n\x1eccc\n\nx/y\n" in
  check "GIT-2 each commit comes back with the files it touched, an empty commit with none"
    (touched = [ ("aaa", [ "core/a.ml"; "README.md" ]); ("bbb", []); ("ccc", [ "x/y" ]) ])

let batch_tests () =
  let out = "aaa blob 3\none\nbbb blob 7\ntw\nenty\np8-board:gone missing\nccc blob 1\nx\n" in
  check "GIT-4 a batch read answers every name in the order asked, with the object's contents, or none for a name it could not read"
    (Git.parse_batch out = [ Some "one"; Some "tw\nenty"; None; Some "x" ]);
  check "a batch asked nothing answers nothing, and an answer cut short ends the reading"
    (Git.parse_batch "" = [] && Git.parse_batch "aaa blob 9\nshort\n" = [])

let file_at_tests () =
  check "GIT-3 a file asked for at a revision that is not there is none, and no command is built by the caller"
    (Git.file_at "/" ~rev:"nope" ~path:"README.md" = None)

(* A repository with two commits and a board, whose objects are then taken away: Git still finds HEAD and the board
   by name but cannot read the history behind them. *)
let broken_repository () =
  let root = Filename.temp_file "broken-repository-" "" in
  Sys.remove root;
  let git args = ignore (Proc.run "git" ([ "-C"; root; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args)) in
  Proc.mkdir_p root;
  git [ "init"; "-q" ];
  git [ "commit"; "-q"; "--allow-empty"; "-m"; "one" ];
  git [ "branch"; "p8-board" ];
  ignore (Proc.run "sh" [ "-c"; "rm -rf \"$1\"/.git/objects/??"; "-"; root ]);
  root

let failure_tests () =
  let unborn = Filename.temp_file "unborn-repository-" "" in
  Sys.remove unborn;
  Proc.mkdir_p unborn;
  ignore (Proc.run "git" [ "-C"; unborn; "init"; "-q" ]);
  let broken = broken_repository () in
  let says sub = function Error e -> has sub e | Ok _ -> false in
  check "GIT-6 a history Git cannot read is an error that says what Git said, and a repository with no commit yet is an empty history"
    (Git.trunk unborn = Ok [] && Git.touched unborn = Ok [] && Git.read_events unborn ~project:"x" = Ok []
    && says "bad object" (Git.trunk broken) && says "bad object" (Git.touched broken)
    && says "git log" (Git.read_events broken ~project:"x") && Result.is_error (Git.clauses broken));
  let garbled = broken ^ "/.git/refs/heads/garbled" in
  Proc.write_file garbled "not a hash\n";
  let nowhere = broken ^ "/nowhere" in
  check "GIT-11 a name nothing has is none, and a name whose commit Git cannot read is an error that says the name and what Git said"
    (Git.resolve unborn "HEAD" = Ok None && Git.head unborn = Ok None && Git.tip unborn "p8-good" = Ok None
    && Git.resolve broken "refs/heads/none" = Ok None && Git.tip broken "none" = Ok None
    && says "refs/heads/p8-board cannot be read as a commit" (Git.tip broken "p8-board")
    && says "bad object" (Git.tip broken "p8-board") && says "bad object" (Git.resolve broken "HEAD")
    && says "ignoring broken ref" (Git.tip broken "garbled")
    && Result.is_error (Git.resolve nowhere "HEAD") && Result.is_error (Git.head nowhere)
    && Result.is_error (Git.is_ancestor broken ~of_:"HEAD" "p8-board"));
  ignore (Proc.run "rm" [ "-rf"; unborn; broken ])

let () =
  git_tests ();
  failure_tests ();
  kind_tests ();
  batch_tests ();
  file_at_tests ();
  tracked_tests ();
  finish ()
