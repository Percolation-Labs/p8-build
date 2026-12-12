(** Where stages announce themselves.

    A stage lives in its own file and registers itself when the program starts. Adding a stage therefore edits no
    shared file: no list of stages, no command list and no shared record of options. The command line, the usage
    text and the build order are all read from here. *)

type context = {
  project : Project.t;
  option : string -> string option;  (** the value given for a command-line option, by its name without dashes *)
  flag : string -> bool;  (** whether a command-line flag was given, by its name without dashes *)
}

type entry = {
  name : string;  (** the stage's name and its subcommand *)
  after : string list;  (** stages that must run before this one. Order comes from these, never from position *)
  summary : string;  (** one line for the usage text *)
  options : (string * string * string) list;
      (** options this stage reads: the name without dashes, what its value is called in the usage text, such as
          [DIR], and one line of help *)
  flags : (string * string) list;  (** flags this stage reads, each with one line of help *)
  opt_in : bool;
      (** a build skips this stage unless the flag with the stage's own name is given. The stage does not declare
          that flag: it exists because the stage is opt-in. Asked for alone, the stage always runs *)
  raw : string option;
      (** one of [flags]. When the stage is run alone with it, its detail is its output: printed as it is, with no
          stage line and nothing added. None for a stage whose detail is only ever an explanation *)
  make : context -> Stage.t;
}

val register : entry -> unit
(** Called once by each stage, at the top level of its own file.
    @raise Invalid_argument if the name is already taken. *)

val entries : unit -> entry list
(** Every registered stage in build order: each one after the stages it names, and by name where that leaves a choice.
    @raise Invalid_argument if a stage names one that is not registered, or if the order has a cycle. *)

val find : string -> entry option

val clear : unit -> unit
(** For tests only. *)
