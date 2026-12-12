type result = { code : int; out : string; err : string }

let read_file path =
  let ic = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in_noerr ic) (fun () -> really_input_string ic (in_channel_length ic))

let rec mkdir_p dir =
  if dir <> "" && dir <> "/" && not (Sys.file_exists dir) then begin
    mkdir_p (Filename.dirname dir);
    try Unix.mkdir dir 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
  end

let write_file path content =
  let tmp = path ^ ".tmp" in
  let oc = open_out_bin tmp in
  output_string oc content;
  close_out oc;
  Sys.rename tmp path

(* Output goes to temporary files, so a command that prints a lot on both streams cannot block. *)
let run ?stdin prog args =
  let tmp suffix = Filename.temp_file "p8b-" suffix in
  let f_in = tmp ".in" and f_out = tmp ".out" and f_err = tmp ".err" in
  let cleanup () = List.iter (fun f -> try Sys.remove f with Sys_error _ -> ()) [ f_in; f_out; f_err ] in
  Fun.protect ~finally:cleanup (fun () ->
      (match stdin with Some s -> write_file f_in s | None -> ());
      let fd_in = Unix.openfile f_in [ Unix.O_RDONLY ] 0 in
      let fd_out = Unix.openfile f_out [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600 in
      let fd_err = Unix.openfile f_err [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600 in
      let close_all () = List.iter Unix.close [ fd_in; fd_out; fd_err ] in
      match Unix.create_process prog (Array.of_list (prog :: args)) fd_in fd_out fd_err with
      | exception Unix.Unix_error (e, _, _) ->
          close_all ();
          { code = 127; out = ""; err = prog ^ ": " ^ Unix.error_message e }
      | pid ->
          close_all ();
          let rec wait () = try snd (Unix.waitpid [] pid) with Unix.Unix_error (Unix.EINTR, _, _) -> wait () in
          let code = match wait () with Unix.WEXITED c -> c | Unix.WSIGNALED s | Unix.WSTOPPED s -> 128 + abs s in
          { code; out = read_file f_out; err = read_file f_err })
