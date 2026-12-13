(** Deliberately broken runs. Each breaks one invariant on origin or the clones after a scenario has run and before
    the facts are read, so a check is seen to fail on a real fault and not only to pass ([p8b scenarios --break]). *)

type t = One_holder | Recorded | Lost_work | Stolen_lease | Stale_decision

val all : t list
val name : t -> string
(** The word [--break] takes, which is also the start of the invariant's name. *)

val of_name : string -> (t, string) result

val invariant : t -> string
(** The name of the invariant {!Scenario_judge} must report broken. *)

val apply : Scenario_world.t -> Scenario_run.t -> t -> (unit, string) result
(** Break it: a second holder of a held module written on origin's board; a commit pushed to origin's main with no
    record; every copy of the agents' work destroyed; a lease taken from an agent while it was acting; origin's board
    rewound past an agent's claim after the agent was told it succeeded. *)
