(** The whole live state of a project as one answer: who is at work and in which one state, what waits, the fault lines
    and the trunk. It is kept on the board as [<project>/state.json], rewritten in the commit of every event by
    {!follower}, so every board commit carries the state it leaves, and [p8 status] prints it. The bytes are the ones
    the tool's Python writer wrote up to 0.0.21, so every release reads the file of every other. *)

type t
(** The state of one board commit. *)

val read : Moment.t -> fresh:bool -> (t, string) result
(** The state the moment leaves. The shared folder is read again when [fresh], and otherwise taken as it was last
    read here unless the moment's newest event may have moved it. *)

val file : t -> string
(** Pure. [state.json] as the board keeps it: the state as JSON with sorted keys, one space of indent, and a newline. *)

val follower : ?worked:(string * float) list -> Project.t -> Board.follower
(** What rewrites [state.json] in the commit of every event the core writes: the state that commit leaves, read from
    the commit it is made on with its files and its event on top. [worked] is the scratch work of this machine. *)

val undelivered : Moment.t -> string list
(** The fault lines of done cards whose commit origin's trunk does not hold, as this clone last saw it. They say what
    this clone holds, so the board's file never carries them and [p8 status] adds them. *)

val lines : t -> undelivered:string list -> string list
(** Pure. The state as lines a person can read aloud. *)

val to_json : t -> undelivered:string list -> Jx.t
(** Pure. The state with the undelivered fault lines added, as [p8 status --json] prints it. *)
