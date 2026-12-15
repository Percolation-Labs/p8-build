(** [p8b sync]: the board in step with origin, as {!Board.sync} keeps it, for the tool and for a person. *)

val usage : string * string
(** The command and what it does, for the usage of p8b. *)

val main : string list -> int
(** Sync, and print the subject of each event dropped on the way, one a line: 0 when origin holds the board, 1 when
    it could not be brought in step, saying why, 2 when the words were not understood. *)
