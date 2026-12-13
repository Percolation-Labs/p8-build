(** [p8b who]: who holds a file or a module's contract, by the one decision of {!Lease.ask}, so every command that says who holds something says
    what an open would be told. *)

type answer =
  | Free  (** no card holds the file: an open is granted *)
  | Held of { hold : Lease.hold; left : float option }
      (** a card holds it on a lease that still runs, with the minutes it has left, none when it has not started *)
  | Lapsed of Lease.hold  (** a card held it, but its lease ran out: the next open takes it over *)

val answer :
  ?step_cap_minutes:int -> Lease.seen -> now:float -> term_minutes:int -> holds:Lease.hold list -> Lease.thing -> answer
(** Pure. Who holds the file or the contract, as {!Lease.ask} decides for an open of it by a card that holds nothing:
    the holder of a module's contract is the one a change to its interface goes to, as a delta or a need. *)

val line : now:float -> Lease.thing -> answer -> Jx.t
(** Pure. One answer as one JSON object: [path] for a file or [contract] for a module's contract, and [card], [holder], [kept] and [left] (minutes) or [until]
    (the time it runs out, HH:MM UTC) when a card holds it, with [lapsed] true when its lease ran out. *)

val run : Project.t -> Lease.thing list -> int
(** Read the board as this clone holds it, with no sync of its own, so a command that has just written to the board,
    which syncs, asks origin nothing more; then print one line of JSON for each file and contract asked about. 0, or 1 when the board could
    not be read. *)
