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
          could be in any of them (aaaaaaaa), and this names no commit, no card and no agent");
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
         Jx.str j "trace" = "unreadable" && Jx.str j "first_bad" = "deadbeefdeadbeef" && Jx.str_opt j "subject" = None));
  check "a clean build with no p8-good says so"
    (Trunk.summary { found with good = None; covered = None; broke = false; trace = Trunk.No_good } = "clean. No p8-good branch yet")

let run dir args =
  let r = Proc.run "git" ([ "-C"; dir; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args) in
  if r.code <> 0 then failwith (String.concat " " args ^ ": " ^ r.err);
  String.trim r.out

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

let () =
  trunk_tests ();
  bisect_tests ();
  finish ()
