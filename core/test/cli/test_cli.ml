(* The command line, read against stages made up here. *)
open P8core
open Support

(* REG-4, REG-12, REG-13, REG-14: the command line knows only what the stages it is given declare. *)
let cli_tests () =
  let entry ?(options = []) ?(flags = []) ?(opt_in = false) ?raw name =
    { Registry.name; after = []; summary = "does " ^ name; options; flags; opt_in; raw;
      make = (fun _ -> { Stage.name; gates = false; run = (fun _ -> Stage.pass "ok") }) }
  in
  let slow = entry ~opt_in:true "slow" in
  let stages = [ entry ~options:[ ("out-dir", "DIR", "write here") ] ~flags:[ ("print", "print it") ] ~raw:"print" "hello"; slow ] in
  check "a registered stage is a command"
    (match Cli.parse stages [ "hello"; "--out-dir"; "d"; "--print"; "--project"; "x" ] with
     | Ok c -> c.name = "hello" && c.options = [ ("out-dir", "d") ] && c.flags = [ "print" ] && c.project = "x"
     | Error _ -> false);
  check "a flag of one stage is read on a build" (match Cli.parse stages [ "build"; "--slow" ] with Ok c -> c.flags = [ "slow" ] | Error _ -> false);
  check "what no stage declares is refused"
    (List.for_all (fun args -> Result.is_error (Cli.parse stages args)) [ [ "deploy" ]; [ "build"; "--nope" ]; [ "hello"; "--out-dir" ]; [] ]
    && Result.is_error (Cli.parse [] [ "hello" ]));
  check "gate, mark, build and watch are commands with no stage at all"
    (List.for_all (fun args -> Result.is_ok (Cli.parse [] args)) [ [ "build" ]; [ "gate" ]; [ "mark" ]; [ "watch"; "--for"; "ida"; "--every"; "5"; "--once" ] ]);
  check "CLI-1 help is asked for after a command as well as alone"
    (List.for_all Cli.help_asked [ [ "--help" ]; [ "-h" ]; [ "help" ]; [ "build"; "--help" ]; [ "hello"; "--print"; "-h" ] ]
    && not (List.exists Cli.help_asked [ []; [ "build" ]; [ "build"; "--project"; "help" ] ]));
  let usage = Cli.usage stages in
  check "REG-13 usage lists each stage, its options with the name of their value, and its flags"
    (List.for_all (fun sub -> has sub usage)
       [ "in order: hello, slow"; "  hello    does hello"; "  --out-dir DIR     write here"; "  --slow            build: include the slow stage"; "  --print           print it"; "  --project DIR " ]);
  let given name flags = { Cli.name; project = "."; options = []; flags } and hello = List.hd stages in
  check "REG-12 a build skips a stage whose entry says opt-in until its flag is given, and no other"
    (Cli.skips slow (given "build" []) && not (Cli.skips slow (given "build" [ "slow" ])) && not (Cli.skips hello (given "build" [])));
  check "REG-14 detail is raw only for a stage whose entry names the flag, and only with it"
    (Cli.raw hello (given "hello" [ "print" ]) && not (Cli.raw hello (given "hello" [])) && not (Cli.raw slow (given "slow" [ "print" ])))

(* CLI-3: a refusal says when each running lease runs out, so nobody asks in a loop. *)
let refusal_tests () =
  let seen = { Lease.events = []; flashes = [ { Flash_types.agent = "Ada"; card = "store"; t = 0.; step = 1; of_ = 2; note = "n"; doing = None; said = None } ]; worked = []; carried = [] } in
  let hold = { Lease.thing = Lease.File "src/store/store.ml"; card = "store"; holder = "Ada"; by = Lease.In_hand } in
  let said = Asking.refusal seen ~now:600. (hold, Some 14.2) in
  check "CLI-3 a refusal names the holder, when it was last heard from, and the minutes and time its lease runs out"
    (has "occupied: the file src/store/store.ml is held by Ada on card store, last heard from 10 minutes ago." said
    && has "Its lease runs out in 15 minutes, at 00:24 UTC" said);
  check "CLI-3 a lease whose holder was never heard from has not started to run"
    (has "not yet heard from on that card" (Asking.refusal { seen with flashes = [] } ~now:600. (hold, None)));
  check "an ask reads its card, its module and who asks, and refuses an extension without a reason"
    (Asking.parse [ "extend"; "orders"; "store"; "--agent"; "Bram"; "--why"; "w"; "--worked"; "store=5";
                    "--tool"; "/opt/p8/tools/p8.py" ]
     = Ok (".", { Asking_words.card = "orders"; agent = "Bram"; want = Extend { module_ = "store"; why = "w" }; worked = [ ("store", 5.) ];
                  tool = Some "/opt/p8/tools/p8.py" })
    && Result.is_error (Asking.parse [ "extend"; "orders"; "store"; "--agent"; "Bram" ]));
  check "an open reads each file and contract it leases, in order, and refuses one that names none"
    (Result.map (fun (_, (a : Asking.ask)) -> a.want) (Asking.parse [ "open"; "orders"; "--agent"; "Bram"; "--file"; "a.ml"; "--contract"; "store"; "--file"; "b.ml" ])
     = Ok (Asking_words.Lease [ Lease.File "a.ml"; Lease.File "b.ml"; Lease.Contract "store" ])
    && Result.is_error (Asking.parse [ "open"; "orders"; "--agent"; "Bram" ]));
  let held = Who.answer seen ~now:600. ~term_minutes:25 ~holds:[ hold ] in
  check "HOLD-8 who holds a file is what the lease decides for an open of it: held with its minutes, lapsed once its lease ran out, free when nobody has it"
    (held (Lease.File "src/store/store.ml") = Who.Held { hold; left = Some 15. } && held (Lease.File "src/store/other.ml") = Who.Free
     && Who.answer seen ~now:6000. ~term_minutes:25 ~holds:[ hold ] (Lease.File "src/store/store.ml") = Who.Lapsed hold);
  let contract = { hold with thing = Lease.Contract "store" } in
  let line = Who.line ~now:600. (Lease.Contract "store") (Who.answer seen ~now:600. ~term_minutes:25 ~holds:[ contract ] (Lease.Contract "store")) in
  check "HOLD-10 who holds a module's contract is answered as a file's is, under contract, with its holder and when its lease runs out"
    (Jx.to_line line = Jx.to_line (`Assoc [ ("contract", `String "store"); ("card", `String "store"); ("holder", `String "Ada"); ("kept", `Bool false);
                                             ("left", `Float 15.); ("until", `String "00:25") ])
     && held (Lease.Contract "orders") = Who.Free)

(* CORE-40: what the commands that only read say, and which words are theirs. *)
let telling_tests () =
  let event text = match Git.parse_event text with Ok e -> e | Error e -> failwith e in
  check "CORE-40 a message is its time, its kind, who said it, its text and the rest as JSON in the order of its keys"
    (Telling.message (event {|{"t": 3661.9, "kind": "note", "project": "shop", "agent": "Ada", "text": "a shelf", "to": "Bo", "card": "caf\u00e9"}|})
     = {|01:01:01 note      Ada       a shelf {"card": "caf\u00e9", "to": "Bo"}|}
    && Telling.message (event {|{"t": 0, "kind": "odd", "project": "shop"}|}) = "00:00:00 odd       -          ");
  check "CORE-40 who is told in words only when it is asked for them, so an older tool still reads its JSON"
    (List.map Telling.knows [ [ "hear" ]; [ "who"; "--plain"; "a" ]; [ "who"; "a" ]; [ "build" ]; [] ] = [ true; true; false; false; false ]);
  let hold = { Lease.thing = Lease.File "a.ml"; card = "store"; holder = "Ada"; by = Lease.In_hand } in
  check "CORE-40 who holds a file is told with when its lease runs out"
    (List.map (Who.held_words ~now:600.) [ Who.Free; Who.Held { hold; left = Some 15. }; Who.Held { hold; left = None }; Who.Lapsed hold ]
     = [ "nobody has it open"; "leased by Ada on card store until 00:25 UTC"; "leased by Ada on card store, its lease not yet started";
         "leased by Ada on card store, whose lease ran out: the next open takes it" ])

(* A project in a scratch repository with one open card, its origin at [url]: the folder. *)
let project_at url =
  let root = Filename.temp_file "p8b-ground" "" in
  Sys.remove root;
  Proc.mkdir_p (Filename.concat root ".p8");
  Proc.write_file (Filename.concat root ".p8/schematic.json") schematic_text;
  let git args = ignore (Proc.run "git" ([ "-C"; root; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args)) in
  List.iter git [ [ "init"; "-q" ]; [ "add"; "-A" ]; [ "commit"; "-q"; "-m"; "design" ]; [ "remote"; "add"; "origin"; url ] ];
  let card : Card_types.card =
    { id = "stock"; module_ = "stock"; title = "Build stock"; accept = None; owner = None; status = Open; surface = [ "stock" ]; extended = None;
      handed_back = None; closed_by = None; opened_for = None; resumed = None; waits_on = None; waits_why = None; box = None; do_ = None;
      rule = None; no_commit = None; files = None; contract = None }
  in
  let opened = { Board.author = "p8"; body = Event_types.Note { agent = "p8"; text = ""; to_ = None; card = None }; say = "stock opened" } in
  ignore (Board.write_card root ~project:"shop" ~blob:None card opened);
  root

(* What a claim prints, from a child whose standard output is a file, with its exit status. *)
let claimed root =
  let out = Filename.temp_file "p8b-said" "" in
  match Unix.fork () with
  | 0 ->
      Unix.dup2 (Unix.openfile out [ Unix.O_WRONLY ] 0) Unix.stdout;
      let code = match Project.load root with Ok p -> Asking.run p (Result.get_ok (Asking.parse [ "claim"; "stock"; "--agent"; "Ida" ]) |> snd) | Error _ -> 9 in
      flush stdout;
      Unix._exit code
  | pid ->
      let status = snd (Unix.waitpid [] pid) in
      (status, Proc.read_file out)

let ground_tests () =
  Unix.putenv "P8_OFFLINE" "";
  let origin = Filename.temp_file "p8b-origin" "" in
  Sys.remove origin;
  ignore (Proc.run "git" [ "init"; "-q"; "--bare"; origin ]);
  let lost, alone = claimed (project_at (origin ^ "-nowhere")) and reached, shared = claimed (project_at origin) in
  check "CLI-4 a lease decided on a board that missed origin says so in its verdict, and one decided on origin's says nothing of it"
    (lost = Unix.WEXITED 0 && has "claimed stock." alone && has "decided on this clone's board alone" alone && has "could not reach origin" alone
    && reached = Unix.WEXITED 0 && has "claimed stock." shared && not (has "board alone" shared) && not (has "not yet on origin" shared))

(* CLI-5: the version is that of the tool the program belongs to, found through the link a release puts on the PATH. *)
let version_tests () =
  let top = Filename.temp_file "p8b-home" "" in
  Sys.remove top;
  let under = List.fold_left Filename.concat top in
  List.iter Proc.mkdir_p [ under [ "bin" ]; under [ "p8"; "tools" ]; under [ "p8"; "core"; "bin" ] ];
  Proc.write_file (under [ "VERSION" ]) "1.1.1\n";
  Proc.write_file (under [ "p8"; "core"; "bin"; "p8b" ]) "";
  Unix.symlink (under [ "p8"; "core"; "bin"; "p8b" ]) (under [ "bin"; "p8b" ]);
  let linked = under [ "bin"; "p8b" ] in
  check "CLI-5 a VERSION with no tool beside it is somebody else's" (Version.beside linked = None && has "no known version" (Version.line linked));
  Proc.write_file (under [ "p8"; "tools"; "p8.py" ]) "";
  check "CLI-5 a tool with no VERSION has none, and takes none from a folder above it" (Version.beside linked = None);
  Proc.write_file (under [ "p8"; "VERSION" ]) "9.8.7\n";
  check "CLI-5 p8b tells the version of the tool it belongs to, through a link" (Version.line linked = "p8b 9.8.7")

(* TXN-37: a put that removes or changes a name an interface declares asks for the module's contract lease; one that only adds, or changes a comment, asks nothing. *)
let contract_tests () =
  let was = "(** The store. *)\ntype 'a t\nval take : 'a t -> int -> 'a option\n(* a note *)\nval size : 'a t -> int\n" in
  let names = Putting.mli_names was in
  check "TXN-37 an interface's names are read by kind and name, with their declarations, comments left out"
    (List.map fst names = [ "type t"; "val take"; "val size" ] && List.assoc "val size" names = "val size : 'a t -> int");
  let broken now = Putting.broken names (Putting.mli_names now) in
  check "TXN-37 a name removed or changed breaks the contract; one added, or a comment changed, does not"
    (broken "type 'a t\nval take : 'a t -> int -> 'a option\n" && broken "type 'a t\nval take : 'a t -> string -> 'a option\nval size : 'a t -> int\n"
     && not (broken (was ^ "val empty : unit -> 'a t\n")) && not (broken ("(* new words *)" ^ was)))

let () =
  contract_tests ();
  cli_tests ();
  version_tests ();
  refusal_tests ();
  telling_tests ();
  ground_tests ();
  finish ()
