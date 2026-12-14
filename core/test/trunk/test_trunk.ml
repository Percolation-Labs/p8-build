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
    (let unread = { found with trace = Trunk.Unreadable "deadbeefdeadbeef" } in
     Trunk.culprit nowhere "deadbeefdeadbeef" = None
     && Trunk.summary unread
        = "5 merges since p8-good, broken by deadbeef, which Git here cannot read, so no subject, no card and no \
           agent"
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
  let traced script =
    let gate dir = [ "sh"; "-c"; Printf.sprintf "n=$(cat '%s/n'); %s" dir script ] in
    (Trunk.find (Result.get_ok (Project.load top)) ~broke:true ~ready:(fun () -> None) ~gate).trace
  in
  check "TRK-1 the Git of this machine traces a planted break to its commit, and a skip that leaves it open names nobody"
    (traced "[ $n -lt 3 ]" = Trunk.Found { commit = List.nth made 2; subject = "step 3"; card = Some "c3"; agent = Some "Ida" }
    && match traced "case $n in 1) exit 0;; 5) exit 1;; *) exit 125;; esac" with Trunk.Undecided l -> List.length l = 3 | _ -> false);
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

let () =
  trunk_tests ();
  objects_tests ();
  bisect_tests ();
  finish ()
