(** The run of one scenario: every agent's steps against the real tool, side by side, on a clock that jumps over
    idle time when the scenario's clock is virtual. *)

type entry = {
  agent : string;
  line : int;  (** the line of the step in the scenario's file *)
  verb : Scenario.verb;
  started : float;  (** virtual seconds since the epoch *)
  ended : float;
  outcome : Scenario_verdict.outcome;
  output : string;
}
(** One command an agent ran, or one step it took without a command. *)

type t = {
  agents : Scenario_agent.t list;  (** each agent as the run left it, in the order they first act *)
  entries : entry list;  (** oldest first *)
  writes : Scenario_agent.write list;  (** oldest first *)
  start : float;  (** virtual time the run began *)
  finish : float;  (** virtual time the last step ended *)
  real_seconds : float;  (** what the run cost on the machine's clock *)
  timed_out : bool;  (** the run hit its limit before every agent was through *)
}

val run : Scenario_world.t -> Scenario.t -> limit:float -> t
(** Run every step. [limit] is the most real seconds the run may take; virtual time is limited to the last step's
    time plus two hours. *)

val virtual_now : Scenario_world.t -> float
(** The virtual now the clock file holds. *)
