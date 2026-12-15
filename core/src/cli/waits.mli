(** [p8b waits]: what the board says waits on somebody, as one line of JSON, by the rules {!Watch} tells the coordinator
    by. The commands of the tool ask it, so no rule of it stands twice. *)

val usage : string * string
(** The command and its one line of help. *)

val main : string list -> int
(** [main words]: answer for the board commit [--at], none for a board not begun, with each card file [--changed
    path=blob] read on top of it and, with [--event], one event read from standard input after its events: the board as a
    commit not made yet leaves it. Printed: [idle], the cards that wait for an agent; and [undelivered], the fault lines
    of done cards that never reached origin's trunk, only when asked with [--undelivered]. With [--needs], [needs] holds
    every need as {!Needs.to_json} writes it. With [--agents], the one state of every agent as {!Roster.to_json} gives
    it, by what [--worked] says of the scratch spaces of this machine. With [--faults],
    [faults] holds every other fault line of the board, the shared folder and the trunk as {!Faults.lines} gives them.
    The exit code is 2 when the words or the board cannot be read, with the reason. *)
