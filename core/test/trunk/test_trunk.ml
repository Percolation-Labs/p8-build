(* The trunk: trailers, bisect's answer, what the trace may name, and the record of a build. *)
open P8core
open Support

let nowhere = "/nowhere-there-is-no-repository-here"

let found =
  { Trunk.head = "h"; good = Some "g"; covered = Some 5; broke = true;
    trace = Trunk.Found { commit = "0123456789abcdef"; subject = "stock: x"; card = Some "stock"; agent = Some "Bram" } }

let trunk_tests () =
  check "the card and agent trailers are read from a commit message"
    (Trunk.trailers "stock: x\n\nwords\n\nCard: stock\nAgent: Bram\nClauses: STK-1" = (Some "stock", Some "Bram")
    && Trunk.trailers "design: x" = (None, None));
  (* TRK-3, TRK-4 and TRK-5 join the story that traces a break: the same build, each time the trace could not
     prove what it would have named. A commit nobody could gate is not an innocent commit. *)
  check "TRK-3 a break is traced to its commit, card and agent only where the trace proved them"
    (Trunk.summary found = "5 merges since p8-good, broken by 01234567 stock: x. Card: stock. Agent: Bram"
    && Trunk.summary { found with trace = Trunk.Cannot_gate "the gate cannot run here at all: no pack" }
       = "5 merges since p8-good, broken. the gate cannot run here at all: no pack, and this names no commit, no \
          card and no agent"
    && Trunk.summary { found with trace = Trunk.Good_already_red "the gate already fails at 1a2b3c4d" }
       = "5 merges since p8-good, broken. the gate already fails at 1a2b3c4d, and this names no commit, no card \
          and no agent"
    && Trunk.summary { found with trace = Trunk.Undecided [ "aaaaaaaa1" ] }
       = "5 merges since p8-good, broken. 1 commit between p8-good and the head could not be gated, so the break \
          could be in any of them (aaaaaaaa), and this names no commit, no card and no agent"
    && Trunk.summary { found with good = None; covered = None; broke = false; trace = Trunk.No_good } = "clean. No p8-good branch yet");
  check "a build is one event with the merges it covered, whether it broke and what it could not gate"
    (let j = Trunk.to_json ~project:"shop" ~t:1.0 found in
     let undecided = Trunk.to_json ~project:"shop" ~t:1.0 { found with trace = Trunk.Undecided [ "aaaaaaaa1" ] } in
     Jx.str j "kind" = "build" && Jx.int_opt j "covered" = Some 5 && Jx.bool j "broke"
     && Jx.str j "first_bad" = "0123456789abcdef" && Jx.str j "card" = "stock" && Jx.strings j "skipped" = []
     && Jx.str undecided "trace" = "undecided" && Jx.str_opt undecided "first_bad" = None
     && Jx.strings undecided "skipped" = [ "aaaaaaaa1" ]);
  check "TRK-2 a commit Git cannot read is reported unreadable, never as a culprit with an empty subject"
    (let unread = { found with trace = Trunk.Unreadable { commit = "deadbeefdeadbeef"; why = "bad object" } } in
     Result.is_error (Trunk.culprit nowhere "deadbeefdeadbeef")
     && Trunk.summary unread
        = "5 merges since p8-good, broken by deadbeef, which Git here cannot read, so no subject, no card and no \
           agent: bad object"
     && (let j = Trunk.to_json ~project:"shop" ~t:1.0 unread in
         Jx.str j "trace" = "unreadable" && Jx.str j "first_bad" = "deadbeefdeadbeef" && Jx.str_opt j "subject" = None))

(* What a command a test needs to have worked printed on its output stream; a failure stops the test naming it. *)
let worked (r : (Proc.output, Proc.failure) result) : string =
  match r with Ok printed -> printed.out | Error f -> failwith (Proc.failure_line f)

let run dir args = String.trim (worked (Proc.run "git" ([ "-C"; dir; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args)))

(* A real history, searched by the Git of this machine, so a version that says its answer in other words is met
   here and not in a release. Commit 3 of 5 plants the break. *)
let bisect_tests () =
  let top = Filename.temp_file "p8b-trunk" "" in
  Sys.remove top;
  Proc.mkdir_p (top ^ "/.p8");
  run top [ "init"; "-q" ] |> ignore;
  Proc.write_file (top ^ "/.p8/schematic.json") schematic_text;
  let commit n =
    Proc.write_file (top ^ "/n") (string_of_int n);
    run top [ "add"; "-A" ] |> ignore;
    run top [ "commit"; "-q"; "-m"; Printf.sprintf "step %d\n\nCard: c%d\nAgent: Ida" n n ] |> ignore;
    run top [ "rev-parse"; "HEAD" ]
  in
  let made = List.map commit [ 1; 2; 3; 4; 5 ] in
  run top [ "branch"; "p8-good"; List.hd made ] |> ignore;
  let traced_by gate =
    (Trunk.find (Result.get_ok (Project.load top)) ~broke:true ~ready:(fun () -> None) ~gate)
    |> Result.map (fun (r : Trunk.result) -> r.trace)
  in
  let traced script = traced_by (fun dir -> [ "sh"; "-c"; Printf.sprintf "n=$(cat '%s/n'); %s" dir script ]) in
  check "TRK-1 the Git of this machine traces a planted break to its commit, and a skip that leaves it open names nobody"
    (traced "[ $n -lt 3 ]" = Ok (Trunk.Found { commit = List.nth made 2; subject = "step 3"; card = Some "c3"; agent = Some "Ida" })
    && match traced "case $n in 1) exit 0;; 5) exit 1;; *) exit 125;; esac" with Ok (Trunk.Undecided l) -> List.length l = 3 | _ -> false);
  (* A gate whose program was never started judged nothing, at the head or anywhere else, so it is a gate that cannot
     run and not a gate that failed at the commit marked good. *)
  check "TRK-3 a gate whose program cannot be started gates no commit, and the trace names none"
    (traced_by (fun _ -> [ Filename.concat top "no-such-gate" ])
     = Ok (Trunk.Cannot_gate "the gate cannot run on a clean checkout of the head, so no commit here can be gated"));
  ignore (Proc.run "rm" [ "-rf"; top ])

(* The stage on a real history as a build runs it, after one gate that passed, while its refs and objects are taken away. *)
let unreadable_tests () =
  let top = Filename.temp_file "p8b-unreadable" "" in
  Sys.remove top;
  Proc.mkdir_p (top ^ "/.p8");
  run top [ "init"; "-q" ] |> ignore;
  Proc.write_file (top ^ "/.p8/schematic.json") schematic_text;
  let commit n = run top [ "commit"; "-q"; "--allow-empty"; "-m"; n ] |> ignore; run top [ "rev-parse"; "HEAD" ] in
  let first = commit "one" in
  let middle = commit "two" in
  let head = commit "three" in
  let project = Result.get_ok (Project.load top) in
  let trunk = (Option.get (Registry.find "trunk")).make { project; option = (fun _ -> None); flag = (fun _ -> false) } in
  let gate = Stage.run { name = "check"; gates = true; run = (fun _ -> Stage.pass "") } in
  let is status words = let o = trunk.run [ gate ] in o.status = status && has words o.summary in
  let set name text = Proc.write_file (top ^ "/.git/refs/heads/" ^ name) (text ^ "\n") in
  let lose sha = Sys.remove (Printf.sprintf "%s/.git/objects/%s/%s" top (String.sub sha 0 2) (String.sub sha 2 38)) in
  let fresh = is Stage.Pass "No p8-good branch yet" in
  set "p8-good" first;
  let clean = is Stage.Pass "2 merges since p8-good, clean" in
  set "p8-good" "not a hash";
  let garbled = is Stage.Fail "ignoring broken ref refs/heads/p8-good" in
  set "p8-good" (String.make 40 'a');
  let gone = is Stage.Fail "bad object aaaa" in
  let event = `Assoc [ ("commit", `String head); ("broke", `Bool false) ] in
  set "p8-builds" (String.make 40 'a');
  let refused = match Trunk.mark project event with Error e -> has "p8-builds" e | Ok _ -> false in
  let kept = String.trim (Proc.read_file (top ^ "/.git/refs/heads/p8-builds")) = String.make 40 'a' in
  set "p8-good" first;
  lose middle;
  let log = is Stage.Fail ("Could not read " ^ middle) in
  lose head;
  let no_head = is Stage.Fail "HEAD cannot be read as a commit" in
  check "TRK-10 a ref or a history Git cannot read fails the trunk stage with what Git said, and a branch that is not there does not"
    (fresh && clean && garbled && gone && log && no_head);
  check "TRK-11 a build is not recorded over a p8-builds that Git cannot read" (refused && kept);
  ignore (Proc.run "rm" [ "-rf"; top ])

(* TRK-7: the lines Git's check prints name the bad object, by the path of its loose file where its content hashes to
   something else; then a real board, sound and then with one of its loose objects cut short by hand. *)
let objects_tests () =
  let said =
    "error: 6c101f7095edcc307d6895935a8051d3f8097a68: hash-path mismatch, found at: .git/objects/75/9d6a5383c3fb2d6afb69eb9f870622e698bea9\n\
     broken link from    tree 7e3af7ff543217a8234cd48aa9873bfce00519c1\n\
     \              to    blob 759d6a5383c3fb2d6afb69eb9f870622e698bea9\n\
     error: corrupt loose object 'ae4fccb73921e7647990e2f4fee4d3f7a55994f3'"
  in
  let top = Filename.temp_file "p8b-objects" "" in
  Sys.remove top;
  Proc.mkdir_p top;
  run top [ "init"; "-q" ] |> ignore;
  let none = Trunk_objects.check top in
  let piped stdin args = String.trim (worked (Proc.run ~stdin "git" ([ "-C"; top ] @ args))) in
  let blob = piped "{}" [ "hash-object"; "-w"; "--stdin" ] in
  let tree = piped ("100644 blob " ^ blob ^ "\tc.json\n") [ "mktree" ] in
  let tip = run top [ "commit-tree"; tree; "-m"; "a card" ] in
  run top [ "update-ref"; "refs/heads/p8-board"; tip ] |> ignore;
  let sound = Trunk_objects.check top in
  let file = Printf.sprintf "%s/.git/objects/%s/%s" top (String.sub tree 0 2) (String.sub tree 2 38) in
  let whole = Proc.read_file file in
  Unix.chmod file 0o644;
  Proc.write_file file (String.sub whole 0 (String.length whole / 2));
  check "TRK-7 every object reachable from the board is checked, and a bad one is named"
    (List.map (fun (f : Trunk_objects.finding) -> f.object_) (Trunk_objects.findings said)
     = [ "759d6a5383c3fb2d6afb69eb9f870622e698bea9"; "ae4fccb73921e7647990e2f4fee4d3f7a55994f3" ]
    && none = Trunk_objects.No_board
    && sound = Trunk_objects.Sound [ "refs/heads/p8-board" ]
    && match Trunk_objects.check top with
       | Trunk_objects.Corrupt bad -> List.exists (fun (f : Trunk_objects.finding) -> f.object_ = tree) bad
       | _ -> false);
  ignore (Proc.run "rm" [ "-rf"; top ])

(* The plan of what a change owes, and the verdict of a clean copy, as p8b verify reads them. *)
let surface_tests () =
  let schematic text = Result.get_ok (Jx.parse text) in
  let g ?(known = fun _ -> false) ?(declared = []) raw files = { Surface.files; raw = schematic raw; known; declared; entry = None } in
  let abc = {|{"modules": [{"id": "a", "homes": ["a", "tests/a"]}, {"id": "b", "homes": ["b", "tests/b"]}, {"id": "c", "homes": ["c", "tests/c"]}], "arrows": [["a", "b"], ["b", "a"]]}|} in
  let f = [ ("a/x.py", "1"); ("b/y.py", "2"); ("c/z.py", "5"); ("tests/a/test_a.py", "3"); ("tests/b/test_b.py", "4"); ("tests/c/test_c.py", "6") ] in
  let w = [ ("tests/c/test_c.py", [ "c"; "b" ]) ] in
  let p = Surface.decide Surface.Commit [ "a/x.py" ] (g ~declared:w abc f) None and d = Surface.decide Surface.Delivery [ "a/x.py" ] (g ~declared:w abc f) None in
  let first = List.assoc "tests/a/test_a.py" p.keys in
  let q = Surface.decide Surface.Commit [ "b/y.py" ] (g ~known:(( = ) first) ~declared:w abc f) None in
  check "VFY-20 a commit owes its own modules' tests, a delivery their users' too, and one test's pass never stands for another's"
    (p.tests = [ "tests/a/test_a.py" ] && q.tests = [ "tests/b/test_b.py"; "tests/c/test_c.py" ] && q.known = []);
  check "VFY-22 a story that declares b on its first line is owed by a commit to b and a delivery of a, b's user, not by a commit to a"
    (d.tests = [ "tests/a/test_a.py"; "tests/b/test_b.py"; "tests/c/test_c.py" ]);
  let ab = {|{"modules": [{"id": "a", "homes": ["a", "tests/a"]}, {"id": "b", "homes": ["b", "tests/b"]}], "arrows": [["b", "a"]]}|} in
  let f = [ ("a/x.py", "1"); ("a/n.md", "5"); ("a/m.ml", "6"); ("a/m.mli", "7"); ("tests/a/test_a.py", "3"); ("tests/b/test_b.py", "4") ] in
  let faced c = Surface.moved_faces (schematic ab) c ~head:f ~base:f in
  check "VFY-21 a note and an .ml kept with its .mli move no face, any other file does, and a delivery owes users' stories only behind a moved face"
    (faced [ "a/n.md"; "a/m.ml" ] = [] && faced [ "a/x.py" ] = [ "a" ] && faced [ "a/m.mli" ] = [ "a" ]
    && (Surface.decide Surface.Delivery [ "a/n.md" ] (g ab f) (Some [])).tests = [ "tests/a/test_a.py" ]
    && (Surface.decide Surface.Delivery [ "a/x.py" ] (g ab f) (Some [ "a" ])).tests = [ "tests/a/test_a.py"; "tests/b/test_b.py" ]);
  let cde = {|{"modules": [{"id": "c", "homes": ["c", "tests/c"]}, {"id": "d", "homes": ["d", "tests/d"]}, {"id": "e", "homes": ["e", "tests/e"]}], "arrows": [["c", "d"]], "things": [{"id": "command cx", "owner": "c"}]}|} in
  let f = [ ("d/y.py", "1"); ("e/z.py", "2"); ("tests/e/test_e.py", "3"); ("tests/d/test_d.py", "4") ] in
  let owed declared = (Surface.decide Surface.Commit [ "d/y.py" ] (g ~declared:[ ("tests/e/test_e.py", declared) ] cde f) None).tests in
  check "VFY-6 a story that runs a command whole is owed by every module its owner reaches"
    (owed [ "e"; "c" ] = [ "tests/d/test_d.py"; "tests/e/test_e.py" ] && owed [ "e" ] = [ "tests/d/test_d.py" ]);
  check "VFY-16 a verdict from a newer tool is read, and a field this tool does not know is passed over"
    (Option.map (fun (v : Verifying.verdict) -> v.summary) (Verifying.verdict_of {|{"failure": null, "detail": "", "secs": 2.5, "summary": "28 passed", "of_a_newer_p8": 1}|}) = Some "28 passed");
  let slow = Verifying.costly [ ("tests/a/test_a.py", 26.5); ("tests/b/test_b.py", 3.0) ] in
  check "VFY-19 a test file past its seconds is named with them"
    (slow = [ "tests/a/test_a.py: 26.5s of processor, past the 20s a story may cost. Make the story cheaper, or split it." ]);
  check "a word is quoted for the shell as Python's shlex.quote quotes it"
    (Verifying.quote "tests/a_b.py" = "tests/a_b.py" && Verifying.quote "a b" = "'a b'" && Verifying.quote "it's" = {|'it'"'"'s'|} && Verifying.quote "" = "''")

let () =
  trunk_tests ();
  objects_tests ();
  bisect_tests ();
  unreadable_tests ();
  surface_tests ();
  finish ()
