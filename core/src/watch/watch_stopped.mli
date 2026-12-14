(** Which agents stopped with a card in hand, and the last each said of its work, so that the one who coordinates is
    told that it happened and why. Judged as a lease is: by {!Lease.last_heard} and the step the holder declared. *)

type hand = {
  card : string;
  holder : string;
  last : float;  (** when the holder was last heard from on the card, in seconds *)
  until : float;  (** when it counts as stopped, if nothing more is heard *)
  words : string option;  (** the last it said of its work: a flash, a progress or a need, never what the tool flashes by itself *)
}
(** One card in hand with the agent that holds it. *)

val in_hand : term:int -> cap:int -> Lease.seen -> Card_types.card list -> hand list
(** Pure. Each card in hand whose holder was heard from on it. [term] is [flow.quiet_minutes] and [cap] is
    [flow.step_cap_minutes]. *)

val line : now:float -> hand -> string
(** Pure. What the coordinator is told: who, on which card, for how long, the last it said and what to do. *)

val flow : Project.t -> string -> int -> int
(** A setting under [flow] that is a whole number above 0, or the default given. *)

val term : Project.t -> int
(** [flow.quiet_minutes] of the project, 10 when it is not set. *)

val read : Project.t -> at:string -> now:float -> Card_types.card list -> (hand list, string) result
(** The cards in hand at the board commit [at], whose cards are given, with the flashes as this clone last fetched
    them and the scratch spaces of this machine. Reads no history when no card is in hand. *)
