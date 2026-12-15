(** [p8b status]: the whole live state of the project, as {!State} reads it, in lines or as JSON; and, with [--file], the
    [state.json] a board commit not made yet must carry, for a tool that writes its own board commits. *)

val usage : string * string
(** The command and its one line of help. *)

val main : string list -> int
(** [main words]: the state of this clone's board as it stands, with what this clone holds undelivered, in lines, or as
    JSON with [--json]. With [--file], the state file of the board commit [--at] with each file [--changed path=blob]
    and the event on standard input read on top. [--worked card=seconds,...] is the scratch work of this machine. 2 when
    the words, the clock or the board cannot be read, with the reason. *)
