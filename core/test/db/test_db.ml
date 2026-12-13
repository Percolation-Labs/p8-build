(* The facts, from the trunk, the board and the recorded builds. *)
open P8core
open Support

let db_tests () =
  let ev body = Result.get_ok (Git.parse_event body) in
  let facts =
    Db.facts ()
      ~trunk:[ { Git.sha = "a"; author = "Stock"; time = 10.; message = "" }; { Git.sha = "b"; author = "Stock"; time = 30.; message = "" } ]
      ~events:[ ev {|{"kind":"claim","t":1.0,"agent":"Stock","card":"stock"}|}; ev {|{"kind":"test","t":2.0,"agent":"Stock","module":"stock","rc":0,"secs":0.4}|};
                ev {|{"kind":"done","t":5.0,"agent":"Stock","card":"stock"}|} ]
  in
  check "facts: one agent, one card with its time, one test run"
    (List.map Jx.to_line facts
    = [ {|{"fact":"agent","agent":"Stock","commits":2,"first":10.0,"last":30.0}|};
        {|{"fact":"card","card":"stock","agent":"Stock","claimed":1.0,"done":5.0,"secs":4.0,"commits":0}|};
        {|{"fact":"test_run","t":2.0,"agent":"Stock","module":"stock","rc":0,"secs":0.4}|} ]);
  let cards =
    Db.facts ~trunk:[]
      ~events:
        [ ev {|{"kind":"claim","t":1.0,"agent":"Ana","card":"one"}|}; ev {|{"kind":"claim","t":2.0,"agent":"Bo","card":"two"}|};
          ev {|{"kind":"commit","t":3.0,"agent":"Bo","card":"two"}|}; ev {|{"kind":"commit","t":4.0,"agent":"Ana","card":"one"}|};
          ev {|{"kind":"done","t":5.0,"agent":"Bo","card":"two"}|} ]
      ()
  in
  check "DB-1 interleaved cards keep their own claims, commits and finishes, in the order they first appear"
    (List.map Jx.to_line cards
    = [ {|{"fact":"card","card":"one","agent":"Ana","claimed":1.0,"done":null,"secs":null,"commits":1}|};
        {|{"fact":"card","card":"two","agent":"Bo","claimed":2.0,"done":5.0,"secs":3.0,"commits":1}|} ]);
  let found = { Trunk.head = "h"; good = Some "g"; covered = Some 5; broke = true;
                trace = Trunk.Found { commit = "0123456789abcdef"; subject = "stock: x"; card = Some "stock"; agent = Some "Bram" } } in
  let j = Trunk.to_json ~project:"shop" ~t:1.0 found in
  let facts = Db.facts ~builds:[ ev (Jx.to_line j) ] ~trunk:[] ~events:[] () in
  check "a recorded build becomes a trunk_build fact"
    (List.map Jx.to_line facts = [ {|{"fact":"trunk_build","t":1.0,"commit":"h","good":"g","covered":5,"broke":true,"trace":"found","first_bad":"0123456789abcdef","card":"stock","agent":"Bram"}|} ])

let public_summary_test () =
  let root = Filename.temp_file "private-project-" "" in
  Sys.remove root;
  Proc.mkdir_p (Filename.concat root ".p8");
  Proc.write_file (Filename.concat root ".p8/schematic.json") schematic_text;
  ignore (Proc.run "git" [ "-C"; root; "init"; "-q" ]);
  let project = Result.get_ok (Project.load root) in
  let context = { Registry.project; option = (fun _ -> None); flag = (fun _ -> false) } in
  let outcome = ((Option.get (Registry.find "db")).make context).run [] in
  check "DB-1 published summary omits the facts output path while retaining board status"
    (outcome.summary = "0 facts, no board branch found"
    && Sys.file_exists (Db.path ~git_dir:project.git_dir ~project:project.schematic.name));
  ignore (Proc.run "rm" [ "-rf"; root ])

let broken_repository_test () =
  let root = Filename.temp_file "broken-project-" "" in
  Sys.remove root;
  Proc.mkdir_p (Filename.concat root ".p8");
  Proc.write_file (Filename.concat root ".p8/schematic.json") schematic_text;
  let git args = ignore (Proc.run "git" ([ "-C"; root; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args)) in
  git [ "init"; "-q" ];
  git [ "add"; "." ];
  git [ "commit"; "-q"; "-m"; "shop: founded" ];
  let project = Result.get_ok (Project.load root) in
  ignore (Proc.run "sh" [ "-c"; "rm -rf \"$1\"/.git/objects/??"; "-"; root ]);
  let context = { Registry.project; option = (fun _ -> None); flag = (fun _ -> false) } in
  let outcome = ((Option.get (Registry.find "db")).make context).run [] in
  check "DB-2 a db stage pointed at a repository whose history Git cannot read fails with Git's error, never a count of no facts"
    (outcome.status = Stage.Fail && has "could not read the history" outcome.summary && has "bad object" outcome.summary);
  ignore (Proc.run "rm" [ "-rf"; root ])

let () =
  public_summary_test ();
  broken_repository_test ();
  db_tests ();
  finish ()
