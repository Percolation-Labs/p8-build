(** [p8b write]: the board commit of one event a tool made, written by the one writer of the board, {!Board.given}, with
    the state.json it leaves ({!State.follower}). *)

val usage : string * string
(** The command and what it does, for the usage of p8b. *)

val main : string list -> int
(** Write it: 0 when written, 1 when a file the tool read had changed meanwhile, 2 when the words or Git failed. *)
