(** The command line of p8b. *)

val usage : string

type command = { name : string; faults : bool; project : string; options : Stages.options }

val parse : string list -> (command, string) result
(** Pure. Reads the arguments after the program name. *)

val main : string array -> int
(** Run and return the exit code: 0 all gates passed, 1 a gating stage failed, 2 the command could not start. *)
