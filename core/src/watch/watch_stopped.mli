(** Which agents stopped with a card in hand, and the last each said of its work, so that the one who coordinates is
    told that it happened and why. Judged as a lease is: by {!Lease.last_heard} and the step the holder declared. *)

type hand = {
  card : string;
  holder : string;
  last : float;  (** when the holder was last heard from on the card, in seconds *)
  until : float;  (** when it counts as stopped, if nothing more is heard *)
  words : string option;  (** the last it said of its work: a note, a flash, a progress or a need, never what the tool flashes by itself *)
  commits : int;  (** how many commits the record holds of the card, 0 while it still has a file open *)
}
(** One card in hand with the agent that holds it. *)

val in_hand : term:int -> cap:int -> Lease.seen -> Card_types.card list -> hand list
(** Pure. Each card in hand whose holder was heard from on it. [term] is [flow.quiet_minutes] and [cap] is
    [flow.step_cap_minutes]. *)

val one_line : string -> string
(** Pure. Words as one line, whatever they hold: each control character is a space. *)

val words : Lease.seen -> holder:string -> card:string -> string option
(** Pure. The last thing, as {!one_line}, that the holder itself said of its work on the card: its progress or a note there, its flash, or a
    note that names no card and a need, made since it took the card. Never what the tool flashes by itself. [p8 status]
    quotes them too, through [p8b waits]. *)

val line : landed:bool -> now:float -> hand -> string
(** Pure. What the coordinator is told: who, on which card, for how long, the last it said and what to do: close the
    card when its work has [landed], else wake the agent or give the card to another. *)

val flow : Project.t -> string -> int -> int
(** A setting under [flow] that is a whole number above 0, or the default given. *)

val term : Project.t -> int
(** [flow.quiet_minutes] of the project, 10 when it is not set. *)

val read : Project.t -> at:string -> now:float -> Card_types.card list -> (hand list, string) result
(** The cards in hand at the board commit [at], whose cards are given, with the flashes as this clone last fetched
    them and the scratch spaces of this machine. Reads no history when no card is in hand. *)

val trunk : string
(** The ref of origin's trunk as this clone last fetched it. *)

val committed : Git.event list -> string -> Git.event list
(** Pure. The commits the record holds of a card, the oldest first, without any that was taken back. *)

val carried : ?commits:string -> Project.t -> string list option
(** The card of each [Card:] line on origin's trunk, as this clone last fetched it, or in the range [commits], one for
    each line. None when this
    clone knows no such trunk or holds only a part of its history, so nothing can be said of what is not there. *)

val landed : Project.t -> hand list -> string list
(** The cards among these whose work is finished: origin's trunk, as this clone last fetched it, carries as many commits
    with the card's [Card:] line as the record holds of it. Reads no history when none has a commit. *)
