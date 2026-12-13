(** What the ending of one agent's command means for that agent. Pure: read once from the exit and the words the
    tool printed, at the edge, and judged from these types after. *)

type outcome =
  | Ok_  (** it did what was asked *)
  | Refused of { holder : string option; retry_in : float option }
      (** an ask for a card, a module or a file (claim, extend, open, put) exiting with status 3 was refused because another holds it: who, when the tool named them, and
          in how many seconds the tool said to ask again, when it said *)
  | Trunk_moved  (** a landing found origin's main moved under it; done again at once *)
  | Failed of string  (** anything else that did not succeed, with the first line the tool said about it *)
  | Killed  (** the harness stopped it part way, as the scenario said *)

val judge : Scenario.verb -> Scenario_spawn.ended -> outcome

val holder_of : string -> string option
(** The agent a refusal names as the holder: the word after "held by" or "occupied by". *)

val minutes_left : string -> float option
(** The minutes a refusal says the lease still runs: the number after "runs out in". *)
