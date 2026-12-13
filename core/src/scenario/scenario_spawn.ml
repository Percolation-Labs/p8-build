type ended = { code : exit; output : string }
and exit = Exited of int | Killed

type t = { pid : int; file : string; mutable killed : bool }

let pid t = t.pid

(* The command runs under sh only to change folder: exec replaces sh, so the pid is the command's own. *)
let start ~dir ~env argv =
  let file = Filename.temp_file "p8scn" ".out" in
  match Unix.openfile file [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600 with
  | exception Unix.Unix_error (e, _, _) -> Error (Printf.sprintf "could not open %s for %s: %s" file (String.concat " " argv) (Unix.error_message e))
  | fd -> (
      let args = Array.of_list ([ "sh"; "-c"; "cd \"$0\" && exec \"$@\""; dir ] @ argv) in
      match Unix.create_process_env "/bin/sh" args env Unix.stdin fd fd with
      | pid -> Unix.close fd; Ok { pid; file; killed = false }
      | exception Unix.Unix_error (e, _, _) ->
          Unix.close fd;
          Error (Printf.sprintf "could not start %s in %s: %s" (String.concat " " argv) dir (Unix.error_message e)))

let collect t status =
  let output = try In_channel.with_open_bin t.file In_channel.input_all with Sys_error _ -> "" in
  (try Sys.remove t.file with Sys_error _ -> ());
  let code = match status with _ when t.killed -> Killed | Unix.WEXITED n -> Exited n | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> Killed in
  { code; output }

let poll t =
  match Unix.waitpid [ Unix.WNOHANG ] t.pid with
  | 0, _ -> None
  | _, status -> Some (collect t status)
  | exception Unix.Unix_error (Unix.EINTR, _, _) -> None

let kill t =
  t.killed <- true;
  try Unix.kill t.pid Sys.sigkill with Unix.Unix_error _ -> ()

let run ~dir ~env argv =
  Result.map
    (fun t ->
      let rec wait () = match Unix.waitpid [] t.pid with _, status -> collect t status | exception Unix.Unix_error (Unix.EINTR, _, _) -> wait () in
      wait ())
    (start ~dir ~env argv)
