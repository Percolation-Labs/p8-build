(* A machine that slept wakes with a connection nobody answers, and Git would wait on it for good. What a person set is kept. *)
let give_up_dead_connections (p : Project.t) =
  let default name value = if Sys.getenv_opt name = None then Unix.putenv name value in
  List.iter (fun (n, v) -> default n v) [ ("GIT_HTTP_LOW_SPEED_LIMIT", "1"); ("GIT_HTTP_LOW_SPEED_TIME", "30"); ("GIT_TERMINAL_PROMPT", "0") ];
  if Sys.getenv_opt "GIT_SSH" = None && Result.is_error (Git.git p.repo [ "config"; "core.sshCommand" ]) then
    default "GIT_SSH_COMMAND" "ssh -o BatchMode=yes -o ConnectTimeout=30 -o ServerAliveInterval=10 -o ServerAliveCountMax=3"

(* Held for as long as this process lives, so two listeners never share out the messages of one name between them. *)
let alone (p : Project.t) ~name =
  let dir = Filename.concat p.git_dir "p8" in
  Proc.mkdir_p dir;
  let file = Filename.concat dir (Printf.sprintf "watch-%s-%s.lock" p.schematic.name name) in
  let fd = Unix.openfile file [ Unix.O_RDWR; Unix.O_CREAT; Unix.O_CLOEXEC ] 0o644 in
  match Unix.lockf fd Unix.F_TLOCK 0 with () -> true | exception Unix.Unix_error ((Unix.EAGAIN | Unix.EACCES), _, _) -> false
