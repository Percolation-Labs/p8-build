(* Proc: the one thing it promises is a refusal, so the story plants the fault it refuses and watches the compiler
   go red on it. *)
open P8core
open Support

(* The compiled interfaces of the library, beside this test in the build folder. A story that cannot find them has
   judged nothing and says so, rather than passing. [PHIL-25] *)
let objs = Filename.concat (Sys.getcwd ()) "../../src/.p8core.objs/byte"

(* Type-check one caller of Proc against the library as it stands. The error stream carries what the compiler said. *)
let compiles source =
  let dir = Filename.temp_file "p8b-proc" "" in
  Sys.remove dir;
  Proc.mkdir_p dir;
  Proc.write_file (Filename.concat dir "caller.ml") source;
  let said = Proc.run "ocamlc" [ "-c"; "-I"; objs; Filename.concat dir "caller.ml" ] in
  ignore (Proc.run "rm" [ "-rf"; dir ]);
  match said with Ok _ -> Ok () | Error (f : Proc.failure) -> Error f.printed.err

let reading_output_tests () =
  let unhandled = "open P8core\n\nlet said () = (Proc.run \"echo\" [ \"hi\" ]).out\n" in
  let handled =
    "open P8core\n\nlet said () =\n  match Proc.run \"echo\" [ \"hi\" ] with Ok printed -> printed.out | Error f -> Proc.failure_line f\n"
  in
  check "PRC-1 what a command printed is reachable only through the Ok of Proc.run, and the compiler refuses a caller that reads it without handling the failure"
    (compiles handled = Ok ()
    && match compiles unhandled with Error said -> has "not a record type" said | Ok () -> false)

let () =
  if not (Sys.file_exists objs) then failwith ("the compiled interfaces of p8core are not at " ^ objs ^ ", so this story judged nothing");
  reading_output_tests ();
  finish ()
