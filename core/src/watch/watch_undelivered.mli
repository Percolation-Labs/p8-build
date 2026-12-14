(** Finished work that origin's trunk does not hold: a card that is done, with a commit on the record that no commit on
    that trunk carries. The Python tool knows the same rule in [tools/p8lib/claim/undelivered.py], for the fault lines
    of [p8 status], and the story [tests/tool-export/test_undelivered_story.py] holds the two to the same cards. *)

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
