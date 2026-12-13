(** The board in step with origin, as tools/p8lib/sync keeps it: fetch once, take in, replay, push. {!Board.sync} is
    this. *)

val sync : ?tool:string -> string -> (string list, string) result
(** As {!Board.sync}. *)

val replay : string -> mine:string -> theirs:string -> (string * string list, string) result
(** [replay dir ~mine ~theirs]: the events [mine] has and [theirs] has not, written again on top of [theirs] with
    their author, time and message, and the subjects of those dropped because a file they change is no longer what
    they started from. [<project>/state.json] is never carried and never a conflict. *)
