(* Test redundancy from planted faults. *)
open P8core
open Support

let faults_tests () =
  let f killed_by = { Faults.module_id = "stock"; kind = "cmp"; line = 1; killed_by } in
  let r = Faults.analyse ~tests:[ "a"; "b"; "c"; "d" ] [ f [ "a" ]; f [ "a"; "b" ]; f []; f [ "c"; "b" ] ] in
  check "faults are counted" (r.planted = 4 && r.caught = 3 && List.length r.uncaught = 1);
  check "a test with no fault of its own is idle" (r.idle = [ "b"; "c"; "d" ]);
  check "each test has its catches and its own catches" (r.per_test = [ ("a", 2, 1); ("b", 2, 0); ("c", 1, 0); ("d", 0, 0) ])

let () =
  faults_tests ();
  finish ()
