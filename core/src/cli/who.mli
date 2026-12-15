(** [p8b who]: who holds a file or a module's contract, by the one decision of {!Lease.ask}, so every command that says who holds something says
    what an open would be told. *)

type answer =
  | Free  (** no card holds the file: an open is granted *)
  | Held of { hold : Lease.hold; left : float option }
      (** a card holds it on a lease that still runs, with the minutes it has left, none when it has not started *)
  | Lapsed of Lease.hold  (** a card held it, but its lease ran out: the next open takes it over *)

val answer :
  Lease.seen -> now:float -> term_minutes:int -> holds:Lease.hold list -> Lease.thing -> answer
(** Pure. Who holds the file or the contract, as {!Lease.ask} decides for an open of it by a card that holds nothing:
    the holder of a module's contract is the one a change to its interface goes to, as a delta or a need. *)

val line : now:float -> Lease.thing -> answer -> Jx.t
(** Pure. One answer as one JSON object: [path] for a file or [contract] for a module's contract, and [card], [holder], [kept] and [left] (minutes) or [until]
    (the time it runs out, HH:MM UTC) when a card holds it, with [lapsed] true when its lease ran out. *)

val run : ?worked:(string * float) list -> Project.t -> Lease.thing list -> int
(** Read the board as this clone holds it, with [worked] as an open is given it (when each card's scratch space last
    changed on this machine), so a holder at work there is held here as it is for an open, with no sync of its own, so a command that has just written to the board,
    which syncs, asks origin nothing more; then print one line of JSON for each file and contract asked about. 0, or 1 when the board could
    not be read. *)

val held_words : now:float -> answer -> string
(** Pure. The same answer in words, as a person is told it. *)

val falls : Project.t -> string list -> (string list, string) result
(** Where each path falls, a line each in the order asked: its module, the card in someone's hands that works in it and
    who holds the file. A folder is answered by the modules its files are of, and a file of a nested project by that
    project's folder. *)

val works : holds:Lease.hold list -> Card_types.card list -> string -> string option -> (string * string) option
(** Pure. The card that works at a file of this module, and its holder: the one that leases the file, else the first of
    these cards in someone's hands whose surface has the module. *)

val nested : Project.t -> (string list, string) result
(** The folders of the projects nested in this one: no module here owns a file of theirs. *)
