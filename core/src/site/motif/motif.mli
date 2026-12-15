(** Motifs: patterns of events that recur on the board's record, each found as instances a person can replay step by
    step on the schematic. Two are known.

    - {!Work}: a card's work. Its holder claims it, the work is verified and committed, and the card is closed.
    - {!Quiet_holder}: a quiet holder gives up what it held. A holder claims a card, falls silent on it past the lease
      term, another agent asks for one of its modules and is refused, and the holding ends: the card is closed,
      handed back or parked, and the asker is granted the module.

    Pure: no processes and no Git. The events and the cards are read by the caller and passed in. *)

type card = { id : string; module_ : string; claimed_with : string list }
(** A card as the board keeps it: its own module, and the modules it held when claimed, which are its surface less
    those [p8 claim --module] added since. *)

val cards_of_board : Jx.t list -> card list
(** Pure. The cards from the card files of the board, as [Git.read_board_cards] reads them. A file with no [id] is no
    card. *)

type refusal = {
  asker : string;
  asker_card : string;
  module_ : string;
  times : int;  (** how many times in a row the asker asked for this module and was refused *)
  until : float;  (** when the last of those asks was refused *)
  silent_minutes : float;  (** how long the holder had been silent on its card at the first of them *)
}
(** One ask for a module held by a quiet holder, refused, and every ask after it by the same agent for the same module
    with nothing else between. *)

type release =
  | Closed  (** the agent closed the card *)
  | Handed_back  (** the card went back on the board, open *)
  | Parked  (** the card was moved to the roadmap *)
(** How a holding ends. *)

type act =
  | Claimed  (** the agent claimed the card *)
  | Verified  (** the agent's commit was verified from a clean copy *)
  | Committed of string  (** the agent committed the card's work, with this hash *)
  | Last_sign of Git.kind  (** the holder's newest event on the card before it fell silent *)
  | Lease_ran_out  (** the holder had been silent on the card for the whole lease term; nothing is recorded here *)
  | Refused of refusal
  | Released of release
  | Granted of string  (** an asker was granted this module *)

type ask = { from_ : string; to_ : string }
(** A module asking for another: the module of the asker's card, and the module asked for. *)

type step = {
  t : float;
  agent : string option;
  act : act;
  nodes : string list;  (** the modules lit at this step *)
  asks : ask list;  (** the asks drawn at this step *)
}

type kind = Work | Quiet_holder

type instance = { kind : kind; card : string; holder : string; steps : step list }
(** One instance of a motif: its steps in the order they happened. *)

val kinds : kind list
(** Pure. Every motif, in the order the page offers them. *)

val find : term_minutes:int -> cards:card list -> Git.event list -> instance list
(** Pure. Every instance of every motif in the events, oldest first, given in the order they were recorded.
    [term_minutes] is [flow.lease_minutes]: a holder silent on its card for longer than that is quiet. A work
    instance needs a claim, a commit and the close of that claim. A quiet holder instance is found when an ask is
    refused while the holder of the module has been silent past the term, and it ends when the card is released,
    followed by the first grant of each module asked for to the agent that asked, by an extension or a claim. *)
