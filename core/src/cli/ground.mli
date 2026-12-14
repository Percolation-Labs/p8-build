(** What an ask of {!Asking} stands on: the board in step with origin, and the world the lease is decided over, read
    from it. Talks to Git and origin and decides nothing. *)

val read_board : Project.t -> (string * float) list -> (Lease.seen * Lease.hold list, string) result
(** [read_board p worked]: the board's events, its cards, the latest flashes and the trunk's [Card:] trailers under
    the project's folder, with [worked] as the Python tool measured it, read as the lease takes them. The events and
    cards are read from the tip the object reader sees, this clone's board or else origin's. An error when any of
    them cannot be read, so a board Git cannot read is never taken for one on which nobody holds anything or every
    holder is silent. *)

val board_events : Project.t -> (Git.event list, string) result
(** Every event of the project on the board, oldest first: this clone's board, else origin's as last fetched. *)

type ground = On_origin | Local_only of string  (** what origin, or Git about it, said *)
(** Where an ask stands: on origin's board as the sync left it, or on this clone's alone. *)

val sync : Project.t -> state_by:string list -> ground
(** [sync p ~state_by]: {!Board.sync}, printing the subject of each event origin's board dropped. The push of the
    board leaves out the guard of the tool [state_by] names (its interpreter, then its p8.py). Origin unreached, a
    lock on origin's board another sync of this clone kept past its retries, or origin that kept moving is
    [Local_only], never a stop. *)

val decided_on : ground -> unit
(** Says, after the verdict, that the lease was decided on this clone's board alone and why; nothing on origin's. *)

val written_on : ground -> unit
(** Says that what the ask wrote is on this clone's board and not yet on origin's, and why; nothing on origin's. *)
