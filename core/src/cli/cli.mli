(** The command line of p8b. Its stage commands and their options are read from {!Registry}: nothing here names a stage. *)

val usage : Registry.entry list -> string
(** Pure. One command for each stage, then the commands that are not stages, then every option and flag the stages declare. *)

type command = {
  name : string;
  project : string;
  options : (string * string) list;  (** each option given, by its name without dashes, with its value *)
  flags : string list;  (** each flag given, by its name without dashes *)
}

val parse : Registry.entry list -> string list -> (command, string) result
(** Pure. Reads the arguments after the program name against the stages given. *)

val main : string array -> int
(** Run and return the exit code: 0 all gates passed, 1 a gating stage failed, 2 the command could not start. *)
