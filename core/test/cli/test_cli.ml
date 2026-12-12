(* The command line, read against stages made up here. *)
open P8core
open Support

(* REG-4, REG-6: the command line knows only what the stages it is given declare. *)
let cli_tests () =
  let entry ?(options = []) ?(flags = []) name =
    { Registry.name; after = []; summary = "does " ^ name; options; flags;
      make = (fun _ -> { Stage.name; gates = false; run = (fun _ -> Stage.pass "ok") }) }
  in
  let slow = entry ~flags:[ ("slow", "build: include slow") ] "slow" in
  let stages = [ entry ~options:[ ("out-dir", "write here") ] ~flags:[ ("print", "print it") ] "hello"; slow ] in
  check "a registered stage is a command"
    (match Cli.parse stages [ "hello"; "--out-dir"; "d"; "--print"; "--project"; "x" ] with
     | Ok c -> c.name = "hello" && c.options = [ ("out-dir", "d") ] && c.flags = [ "print" ] && c.project = "x"
     | Error _ -> false);
  check "a flag of one stage is read on a build" (match Cli.parse stages [ "build"; "--slow" ] with Ok c -> c.flags = [ "slow" ] | Error _ -> false);
  check "what no stage declares is refused"
    (List.for_all (fun args -> Result.is_error (Cli.parse stages args)) [ [ "deploy" ]; [ "build"; "--nope" ]; [ "hello"; "--out-dir" ]; [] ]
    && Result.is_error (Cli.parse [] [ "hello" ]));
  check "gate, mark and build are commands with no stage at all" (List.for_all (fun n -> Result.is_ok (Cli.parse [] [ n ])) [ "build"; "gate"; "mark" ]);
  let usage = Cli.usage stages in
  check "usage lists each stage, its options and its flags"
    (List.for_all (fun sub -> has sub usage)
       [ "in order: hello, slow"; "  hello    does hello"; "  --out-dir VALUE   write here"; "  --print           print it"; "  --project DIR " ]);
  check "a stage with a flag of its own name is opt-in" (Stages.opt_in slow && not (Stages.opt_in (List.hd stages)))

let () =
  cli_tests ();
  finish ()
