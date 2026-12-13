(* The clock seam: a virtual now from the file P8_CLOCK names, the machine's clock without it, and no made-up time. *)
open P8core
open Support

let file text =
  let path = Filename.temp_file "p8clock" ".txt" in
  Out_channel.with_open_bin path (fun oc -> output_string oc text);
  path

let () =
  check "CLK-1: a clock file's number is the time" (Clock.parse " 1797180000.5\n" = Ok 1797180000.5);
  check "CLK-1: text that is no number is an error" (Result.is_error (Clock.parse "soon"));
  Unix.putenv Clock.variable (file "1797180000");
  check "CLK-1: with P8_CLOCK set, now is the file's time" (Clock.now () = Ok 1797180000.);
  Unix.putenv Clock.variable "/nonexistent/p8clock";
  check "CLK-1: a P8_CLOCK file that cannot be read is an error, never the machine's clock" (Result.is_error (Clock.now ()));
  Unix.putenv Clock.variable "";
  let real = Unix.gettimeofday () in
  check "CLK-1: without P8_CLOCK, now is the machine's clock"
    (match Clock.now () with Ok t -> Float.abs (t -. real) < 5. | Error _ -> false);
  finish ()
