(* The registry orders stages by what they say they follow, never by where they were written. *)
open P8core

let stage name = { Stage.name; gates = false; run = (fun _ -> Stage.pass "ok") }
let entry ?(after = []) name = { Registry.name; after; summary = name; options = []; flags = []; opt_in = false; raw = None; make = (fun _ -> stage name) }
let names () = List.map (fun (e : Registry.entry) -> e.name) (Registry.entries ())
let fails f = try ignore (f ()); false with Invalid_argument _ -> true

let () =
  Registry.clear ();
  List.iter Registry.register [ entry ~after:[ "db"; "book" ] "site"; entry "check"; entry ~after:[ "test" ] "book"; entry ~after:[ "check" ] "test"; entry ~after:[ "test" ] "db" ];
  assert (names () = [ "check"; "test"; "book"; "db"; "site" ]);
  assert (Registry.find "db" <> None && Registry.find "nope" = None);
  assert (fails (fun () -> Registry.register (entry "check")));
  Registry.register (entry ~after:[ "nope" ] "lint");
  assert (fails Registry.entries);
  Registry.clear ();
  List.iter Registry.register [ entry ~after:[ "b" ] "a"; entry ~after:[ "a" ] "b" ];
  assert (fails Registry.entries);
  print_endline "registry: 5 checks pass"
