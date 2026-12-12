(** What stages share, and the check and test stages, which register from here.
    There is no list of stages: every stage registers itself, and the build is read from {!Registry}. *)

val pack_option : string * string
(** The [--pack] option, declared by every stage that asks the language pack. *)

val pack : Registry.context -> (Pack.t, string) result
(** The project's language pack: the one named by [--pack], else by the settings, else the first that fits the code. *)

val with_pack : Registry.context -> string -> (Jx.t -> Stage.outcome) -> Stage.outcome
(** Ask the project's language pack one verb and judge its answer. A pack that cannot be found or called is a Fail. *)

val keep : string -> Jx.t -> unit
(** Keep what a stage found as one line of JSON in this file, for a later stage or a later build. *)

val opt_in : Registry.entry -> bool
(** A stage that declares a flag with its own name runs in a build only when that flag is given. *)

val gates : Registry.context -> Stage.t list
(** The gating stages, in build order. *)
