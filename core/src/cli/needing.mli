(** [p8b needs]: the needs on the record under the file each asks for, as {!Needs} judges them. [p8 needs] prints it. *)

val usage : string * string
(** The command and its one line of help. *)

val main : string list -> int
(** [main words]: the needs somebody waits for and nobody took, or with [--all] every need and where it stands. Under each
    file: the module that owns it, who holds it, and each need by the name an Answers line gives it. With [--json], the
    same as JSON. 2 when the words or the board cannot be read, with the reason. *)
