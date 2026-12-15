(** Finished work that origin's trunk does not hold: a card that is done, with a commit on the record that no commit on
    that trunk carries: the one rule of it. {!Watch} tells the coordinator by it, and [p8b status] gives [p8 status] and
    [p8 board] their fault lines by it. A card is matched by its [Card:] line and not by a hash, since a delivery by
    rebase and a follow make a commit again under another one. *)

type late = {
  card : string;
  closed : float;  (** when the card was closed, in seconds *)
  commits : (string * string) list;  (** the commits the record holds of it, each with the agent that made it *)
}

val waiting : Git.event list -> Card_types.card list -> late list
(** Pure. The done cards that owe a delivery, by the events of the board, the oldest first: each with a commit that was
    not taken back, and not marked [no_commit]. Which of them have landed is for the caller to ask the trunk. *)

val told : now:float -> limit:int -> late list -> late list * late list
(** Pure. The cards to tell of now, and the rest. [limit] is [flow.card_minutes], and a card may wait six times that.
    Once one is past it, every card that passes it within half of [limit] is told of with it, in one wake. *)

val line : now:float -> limit:int -> late -> string
(** Pure. What the coordinator is told of one card: its commits with their agents, and how long it has waited. *)

val faults : Project.t -> now:float -> limit:int -> late list -> string list
(** One fault line for each card past its limit that origin's trunk, as this clone last saw it, does not carry: its
    commits with their agents, how long it has waited, and what delivers it from where the commits are. None where there
    is no such trunk to ask, or where this clone holds only a part of its history. One read of the history, and one
    more only when a card is named. What it says of this clone is true of this clone only, so no board file holds it. *)
