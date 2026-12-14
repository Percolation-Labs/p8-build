(** Every agent once, in exactly one state: working, blocked, finished or stopped. A silence is one of them, so nobody has
    to guess what it means. [p8b waits --agents] gives it to [p8 status], [p8 board] and the state file. *)

type state = Working | Blocked | Stopped | Finished

type known = { name : string; aliases : string list; role : string; at : string; started : float }
(** An agent that announced itself, whatever it has been called: the name it has now and those it had before. *)

type agent = {
  name : string;
  known : known option;  (** none for one that holds or just closed a card and never announced itself *)
  state : state;
  hands : Standing.hand list;  (** its cards in hand *)
  last : string option;  (** the card it closed last, when it is finished *)
  reason : string option;  (** what a blocked one waits on *)
  quiet : float option;  (** the minutes since it was last heard from *)
}

type t = { agents : agent list;  (** by name *) hands : Standing.hand list;  (** by card *) closed : Standing.closed list }

val announced : Git.event list -> known list
(** Pure. The fold of the announcements. A rename keeps the role, the place and the start unless it says otherwise, and
    announcing again under the same name is a new start. *)

val read : Moment.t -> Needs.t list -> t
(** Pure. Those that announced themselves, and any other that holds a card or closed one within [flow.card_minutes]. One
    with cards works while it is heard from on any of them, inside [flow.quiet_minutes], and is blocked when each
    it is heard from on waits. One with none is finished when the last card it took is closed; a coordinator or a
    verifier, whose work is no card, works while it is heard from. *)

val lines : t -> (string * string option) list
(** Pure. Every agent in plain lines, each with where the minutes of its card went, if it is about one. Those that finished
    longer ago share one line, so the list does not grow with the age of the project. *)

val to_json : Moment.t -> t -> (string * Jx.t) list
(** Pure. [agents], [roster], [lines] and [no_sign], as the answer of [p8b waits --agents] carries them. *)
