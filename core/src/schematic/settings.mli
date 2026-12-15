(** The choices a team makes: every setting there is, from the table [settings.json] beside this file. While p8 set is the
    tool's, tools/p8lib/settings holds each default and its choices as well. *)

type t = {
  key : string;  (** its section and its name, as [flow.card_minutes] *)
  default : Jx.t;  (** null where this machine gives it, as for [flow.agents] *)
  choices : Jx.t;  (** the list of the values it may take, or words for the kind of value *)
  means : string;
  enforced : string;  (** what makes the choice hold *)
}

val all : t list
(** Every setting, in the order a person reads them. *)

val processors : unit -> int
(** How many agents this machine can serve at once: the processors this process may run on, never fewer than one. *)

val value : Schematic.config -> t -> (Jx.t, string) result
(** What the project set, or the default. An error when the project set a value the setting may not take. *)

val read : Schematic.config -> string -> Jx.t
(** The same by key, with the default in place of a value the setting may not take, which p8 check reports. *)

val number : Schematic.config -> string -> int

val given : Schematic.config -> string list
(** Pure. Every key the settings file of the project holds, also one that is no setting, or no longer one. *)
