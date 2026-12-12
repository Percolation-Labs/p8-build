(* A language pack's manifest. *)
open P8core
open Support

let pack_tests () =
  let p = Result.get_ok (Pack.of_manifest ~dir:"/x/packs/py" {|{"name":"py","command":["python3","{pack}/pack.py"],"extensions":[".py"]}|}) in
  check "a pack manifest names its command" (p.command = [ "python3"; "/x/packs/py/pack.py" ] && p.name = "py")

let () =
  pack_tests ();
  finish ()
