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
  let seen = { Lease.events = []; flashes = [ { Flash_types.agent = "Ada"; card = "store"; t = 0.; step = 1; of_ = 2; note = "n" } ]; worked = []; carried = [] } in
  let hold = { Lease.module_ = "store"; card = "store"; holder = "Ada" } in
  let said = Asking.refusal seen ~now:600. (hold, Some 14.2) in
  check "CLI-3 a refusal names the holder, when it was last heard from, and the minutes and time its lease runs out"
    (has "occupied: the module store is held by Ada on card store, last heard from 10 minutes ago." said
    && has "Its lease runs out in 15 minutes, at 00:24 UTC" said);
  check "CLI-3 a lease whose holder was never heard from has not started to run"
    (has "not yet heard from on that card" (Asking.refusal { seen with flashes = [] } ~now:600. (hold, None)));
  check "an ask reads its card, its module and who asks, and refuses an extension without a reason"
    (Asking.parse [ "extend"; "orders"; "store"; "--agent"; "Bram"; "--why"; "w"; "--worked"; "store=5";
                    "--state-by"; "/usr/bin/python3"; "--state-by"; "/opt/p8/tools/p8.py" ]
     = Ok (".", { Asking.card = "orders"; agent = "Bram"; module_ = Some "store"; why = "w"; worked = [ ("store", 5.) ];
                  state_by = [ "/usr/bin/python3"; "/opt/p8/tools/p8.py" ] })
    && Result.is_error (Asking.parse [ "extend"; "orders"; "store"; "--agent"; "Bram" ]));
  check "flow.lease_minutes is read, 25 when it is not a positive whole number"
    (Asking.term (`Assoc [ ("flow", `Assoc [ ("lease_minutes", `Int 1) ]) ]) = 1 && Asking.term (`Assoc []) = 25)

let () =
  cli_tests ();
  refusal_tests ();
  finish ()
