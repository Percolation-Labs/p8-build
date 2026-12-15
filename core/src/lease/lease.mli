(** The one decision about who holds what. Every ask, a claim, an open, a put that changes a contract, goes through
    {!ask}, and the asker decides nothing.

    A card in hand holds two kinds of thing, each on a lease. A file lease is on one file the card has open: p8 open
    takes it and a commit or a drop gives it back, so two cards work in one module on files apart. A contract lease is
    on one module's contract, its interface files and its schematic entry: it is exclusive for the whole module, it is
    settled when the card is cut with [p8 cut --contract], and a put that changes an exported signature needs it.

    Every lease runs while its holder is heard from on that card, and it runs out once the holder has been silent on it
    past the term, [flow.lease_minutes]. A holder may declare how long its step will take, and the lease then runs at
    least until that step has passed, within a cap. A lease that has run out is handed over at once to whoever asks;
    one that is still running is refused with the time it runs out.

    Pure: no processes and no Git. What the board and the trunk say is read by the caller and passed in. *)

type thing =
  | File of string  (** one file, by its path in the project *)
  | Contract of string  (** the contract of one module, by the module's id *)

type by =
  | In_hand  (** the card is in its holder's hands, status [doing] *)
  | Kept
      (** the card was handed back with this file put in the shared folder and not committed: the card keeps it for
          whoever claims the card next, or for the next card that opens the file, so the put is never left with no
          owner *)

type hold = { thing : thing; card : string; holder : string; by : by }
(** One thing held by one card, by the agent that holds the card or, when [Kept], the agent that held it last. *)

type seen = {
  events : Git.event list;  (** the events on the board, oldest first *)
  flashes : Flash_types.flash list;  (** the latest flash of each agent *)
  worked : (string * float) list;
      (** by card, when its scratch space last changed on this machine; another machine sees only events and flashes *)
  carried : string list;  (** the cards a commit on the trunk names in its [Card:] trailer *)
}
(** Everything a lease is measured by. *)

type outcome =
  | Handed_back  (** the card goes back on the board, open, with no holder and no file leases *)
  | Closed
      (** the card is closed, status done: a trunk commit carries its [Card:] trailer and a [verified] event names it,
          so its work is in and handing it back open would leave an orphan *)
  | Carried
      (** a file the card kept after a hand-back goes to the card that asked for it, with what was put in it: that
          card's commit carries it. The kept card stays as it is and gives up only this file. *)

type verdict =
  | Granted  (** no other card in hand holds anything asked for *)
  | Taken_over of (hold * outcome) list
      (** everything asked for that another card held was held on a lease that ran out: one entry for each such
          thing, in the order asked. Every hold of one card has the same outcome, so the caller writes each card
          once, then grants the ask. *)
  | Refused of (hold * float option) list
      (** at least one thing asked for is held on a lease that still runs: one entry for each such thing, in the
          order asked, with the minutes until its lease runs out, or none when its holder was never heard from on that
          card, so the lease has not started to run. Nothing is taken over, so a refused ask changes nothing and may be
          asked again once the soonest of those minutes has passed. *)

val holds : Card_types.card list -> hold list
(** Pure. The holds on the board, from its cards read into the global type Card: for each card whose status is
    [doing] and that has an owner, a file lease on each of its [files] and a contract lease on each module of its
    [contract], sorted by card then thing. A card handed back open keeps a file lease on each of its [files], held
    [Kept] in the name of the agent it was handed back from; any other card not in hand holds nothing. *)

val last_heard : seen -> holder:string -> card:string -> float option
(** The newest of the holder's events on the card, its flash if that names the card, and the card's scratch work.
    None when there is no sign of the holder on that card at all. *)

type step = {
  declared : float;  (** when the holder declared it, in seconds: the time of its [progress] event *)
  minutes : float;  (** how long the holder said the step would take *)
}
(** A step a holder declared on its card with [p8 progress --minutes]: a [progress] event on the board that carries
    [minutes]. *)

val declared : seen -> holder:string -> card:string -> step option
(** The newest step the holder declared on that card. None when it declared none. *)

val closable : seen -> string -> bool
(** Whether a card's work is in: a trunk commit carries its [Card:] trailer and a [verified] event names it. *)

val step_cap : float
(** The longest a declared step holds a lease, in minutes from when it was declared: 100. *)

val ask :
  now:float -> term_minutes:int -> seen -> holds:hold list -> card:string -> things:thing list -> verdict
(** [ask ~now ~term_minutes seen ~holds ~card ~things]: the verdict on the card [card] asking for these things.
    Holds of [card] itself never stand in its way. A lease has run out when its holder has been silent on its card
    for more than [term_minutes] minutes at [now], and the newest step it {!declared} there has passed. A step holds
    the lease for at most {!step_cap} minutes from when it was declared, so
    a holder that declared a long step and stopped does not hold anything for good. A [Kept] hold is always handed over,
    [Carried], because its holder was already gone when its card was handed back. *)
