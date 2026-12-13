(** The shell that starts the commands of a scenario's agents side by side and tells when each has ended. It only
    talks to the operating system: what a command's ending means is judged elsewhere. *)

type t
(** One command started and not yet collected. *)

type ended = { code : exit; output : string  (** what it printed, both streams in order *) }

and exit =
  | Exited of int
  | Killed  (** stopped by {!kill}, as a machine that dies would stop it *)

val start : dir:string -> env:string array -> string list -> (t, string) result
(** [start ~dir ~env argv] starts [argv] in the folder [dir] with exactly this environment, its output going to a
    file of its own. An error when it could not be started. *)

val poll : t -> ended option
(** The ending once the command has ended, none while it runs. Never waits. *)

val kill : t -> unit
(** Stop the command at once, with SIGKILL. {!poll} then gives [Killed]. *)

val pid : t -> int

val run : dir:string -> env:string array -> string list -> (ended, string) result
(** Start a command and wait for its ending. *)
