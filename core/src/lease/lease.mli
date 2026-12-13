(** The one decision about who holds a module. Every ask for a module, a claim, an extension or a put, goes through
    {!ask}, and the asker decides nothing.

    A card in hand holds each module of its surface on a lease. The lease runs while its holder is heard from on that
    card, and it runs out once the holder has been silent on it past the term, [flow.lease_minutes]. A lease that has
    run out is handed over at once to whoever asks; one that is still running is refused with the time it runs out.

    Pure: no processes and no Git. What the board and the trunk say is read by the caller and passed in. *)

type hold = { module_ : string; card : string; holder : string }
(** One module held by one card in hand, by the agent that holds the card. *)

type seen = {
  events : Git.event list;  (** the events on the board, oldest first *)
  flashes : Jx.t list;  (** the latest flash of each agent, each with [agent], [card] and [t] *)
  worked : (string * float) list;
      (** by card, when its scratch space last changed on this machine; another machine sees only events and flashes *)
  carried : string list;  (** the cards a commit on the trunk names in its [Card:] trailer *)
}
(** Everything a lease is measured by. *)

type outcome =
  | Handed_back  (** the card goes back on the board, open, with no holder *)
  | Closed
      (** the card is closed, status done: a trunk commit carries its [Card:] trailer and a [verified] event names it,
          so its work is in and handing it back open would leave an orphan *)

type verdict =
  | Granted  (** no other card in hand holds any module asked for *)
  | Taken_over of (hold * outcome) list
      (** every module asked for that another card held was held on a lease that ran out: one entry for each such
          module, in the order asked. Every hold of one card has the same outcome, so the caller writes each card
          once, then grants the ask. *)
  | Refused of (hold * float option) list
      (** at least one module asked for is held on a lease that still runs: one entry for each such module, in the
          order asked, with the minutes until its lease runs out, or none when its holder was never heard from on that
          card, so the lease has not started to run. Nothing is taken over, so a refused ask changes nothing and may be
          asked again once the soonest of those minutes has passed. *)

val holds : Jx.t list -> hold list
(** The holds on the board, from its cards as {!Git.read_board_cards} reads them: one for each module in the surface of a
    card whose status is [doing] and that has an owner, sorted by card then module. *)

val last_heard : seen -> holder:string -> card:string -> float option
(** The newest of the holder's events on the card, its flash if that names the card, and the card's scratch work.
    None when there is no sign of the holder on that card at all. *)

val closable : seen -> string -> bool
(** Whether a card's work is in: a trunk commit carries its [Card:] trailer and a [verified] event names it. *)

val ask :
  now:float -> term_minutes:int -> seen -> holds:hold list -> card:string -> modules:string list -> verdict
(** [ask ~now ~term_minutes seen ~holds ~card ~modules]: the verdict on the card [card] asking for these modules.
    Holds of [card] itself never stand in its way. A lease has run out when its holder has been silent on its card
    for more than [term_minutes] minutes at [now]. *)
