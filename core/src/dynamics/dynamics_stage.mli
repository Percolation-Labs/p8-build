(** The dynamics stage: every build checks the declared sequences ({!Dynamics.declared}) against the board's history,
    read once, and reports each instance that fits, each still running and every escape, with time, card and agent.
    It only reports: the history cannot be rewritten, so an escape found in it is a finding, never a red trunk. The
    stage registers itself; nothing else names it. *)

val term_minutes : Jx.t -> int
(** Pure. [flow.lease_minutes] from the settings as read, 25 when it is missing or not a positive whole number. *)

val lines : Dynamics.report -> string list
(** Pure. One line for each escape, then each instance still running, then each that fits, then each event the
    global type refused: the time (UTC), the sequence, the card, the agent and what happened. *)
