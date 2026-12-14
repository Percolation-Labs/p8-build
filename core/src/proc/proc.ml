type output = { out : string; err : string }
type ending = Exited of int | Signalled of int | Not_started of string
type failure = { prog : string; args : string list; ending : ending; printed : output }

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

let ending_line = function
  | Exited code -> Printf.sprintf "exit %d" code
  | Signalled signal -> Printf.sprintf "killed by signal %d" signal
  | Not_started said -> "could not be started: " ^ said

let failure_line (f : failure) =
  let attempted = String.concat " " (f.prog :: f.args) in
  let ended = ending_line f.ending in
  let said = String.trim (if String.trim f.printed.err = "" then f.printed.out else f.printed.err) in
  if said = "" then Printf.sprintf "%s: %s" attempted ended else Printf.sprintf "%s: %s: %s" attempted ended said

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
          Error { prog; args; ending = Not_started (Unix.error_message e); printed = { out = ""; err = "" } }
      | pid ->
          close_all ();
          let rec wait () = try snd (Unix.waitpid [] pid) with Unix.Unix_error (Unix.EINTR, _, _) -> wait () in
          let status = wait () in
          let printed = { out = read_file f_out; err = read_file f_err } in
          (match status with
          | Unix.WEXITED 0 -> Ok printed
          | Unix.WEXITED code -> Error { prog; args; ending = Exited code; printed }
          | Unix.WSIGNALED signal | Unix.WSTOPPED signal -> Error { prog; args; ending = Signalled (abs signal); printed }))
