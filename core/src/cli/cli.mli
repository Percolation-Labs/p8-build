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

val skips : Registry.entry -> command -> bool
(** Pure. Whether a build leaves this stage out: its entry says it is opt-in and the flag with its name was not given. *)

val raw : Registry.entry -> command -> bool
(** Pure. Whether this stage, run alone, gives its detail as its whole output: its entry names a flag for that and
    the flag was given. *)

val help_asked : string list -> bool
(** Pure. Whether the arguments after the program name ask for the usage text: [help] as the command, or [-h] or
    [--help] anywhere, after a command too. The usage is then printed and nothing runs. *)

val main : string array -> int
(** Run and return the exit code: 0 all gates passed, 1 a gating stage failed, 2 the command could not start.
    [claim] and [extend] are asks for modules ({!Asking}): 0 granted, 1 refused by a rule of the card, 3 occupied. *)
