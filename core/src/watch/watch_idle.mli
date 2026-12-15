(** Which open cards wait for an agent, and since when: the one rule of it. {!Watch} tells the coordinator by
    it, and [p8b status] answers [p8 status], the fault lines of [p8 board] and the board's state file by it. *)

type spell = {
  card : string;
  opened : float;  (** when the card last became open, in seconds *)
  free : float;  (** when nothing stood before it any more: [opened], or later for a card that was queued *)
}
(** One open card that an agent could take now. *)

val free : drawn:string list -> Git.event list -> Card_types.card list -> spell list
(** Pure. The open cards of a board that an agent could take now, judged by the events of that board, the oldest
    first. Before a card stands each card in play that holds a contract it was cut with, and before a founding card
    each earlier one that is neither done nor parked. [drawn] is the cards of the schematic in order, which says what
    the founding cards are. A card whose opening is not on the record counts from the first event. *)

val told : now:float -> limit:int -> spell list -> spell list * spell list
(** Pure. The cards to tell of now, and the rest. Nothing is told until one card has been free for longer than
    [limit] minutes. Then every card that is past half of them is told of with it, so cards that would pass within
    minutes of each other are one wake. *)

val overdue : now:float -> limit:int -> spell list -> string list
(** Pure. The cards that wait for an agent: free for longer than [limit] minutes, sorted. *)

val line : now:float -> limit:int -> spell -> string
(** Pure. What the coordinator is told of one card: how long it was free, how long open when that is longer, and what
    to do. *)
