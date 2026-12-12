(** Run an external command and collect what it printed. *)

type result = { code : int; out : string; err : string }

val run : ?stdin:string -> string -> string list -> result
(** [run prog args] waits for the command to end. A command that cannot be started has code 127. *)

val read_file : string -> string
val write_file : string -> string -> unit
(** Writes to a temporary file beside the target and renames it, so a reader never sees half a file. *)

val mkdir_p : string -> unit
