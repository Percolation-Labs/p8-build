(** The numbers of one run and the invariants it must keep. Pure: everything is read before, by {!Scenario_run} and
    {!Scenario_facts}.

    The invariants are failures, never numbers:
    - one holder: no file and no contract held by two cards in hand at once, after any board commit; where the tool
      leases whole modules (no card carries files or a contract), no module in the surface of two;
    - recorded: every commit on origin's main since the founding matches a [commit] event on the board, by its patch
      id, so a commit replayed by a landing is matched by what it changes and never by its hash;
    - no lost work: the last text each agent wrote to each path is in some ref of origin or a clone, in a scratch
      copy, or in a clone's working folder, or every line of it the founding did not have is in the trunk's or a
      clone's copy of that file, as a merge takes it in;
    - no stolen live lease: no lease was taken from an agent that was still acting;
    - no stale decision: every claim, extension, close, hand-back, need and declared step an agent was told had
      succeeded is on origin's board at the end. *)

type invariant = { name : string; held : bool; detail : string list }

type agent = {
  name : string;
  to_land : float option;  (** seconds from its first step to its last landing; none when it never landed *)
  blocked : float;
  blocked_on : (string * float) list;
  idle : float;
  refusals : int;
  failures : int;  (** commands that failed with no refusal *)
  said : string list;  (** the first line each failed command printed, for the reason behind a number *)
  warned : string list;  (** each line starting "p8:" that a command which succeeded printed, such as a board it could not push *)
  landed : int;  (** its commits on origin's main *)
  redone : int;
      (** the work it spent and did not keep, in commits: each commit the board says was taken back, and each commit
          it recorded whose content no commit of origin's main carries. It counts commits, never the seconds they
          cost; it sees nothing an agent did twice before it committed; and a commit a landing replayed carries the
          same content and is not counted, so a delivery that waited for another is not read as work redone. *)
  commands : int;
  board_writes : int;  (** its board writes the tool tallied *)
  rounds_max : int;  (** the most rounds of fetch and push one of them took *)
  rounds_mean : float;
}

type t = {
  id : string;
  title : string;
  clock : Scenario.clock;
  real_seconds : float;
  cpu_seconds : float;  (** processor seconds of the whole scenario: founding, run, facts, and every command it started *)
  scenario_seconds : float;
  timed_out : bool;
  agents : agent list;
  escapes : int;  (** failing lines of the trunk build after every landed commit was verified *)
  first_named : float option;  (** seconds from the last landing until the first failure was named *)
  orphaned : int;  (** scratch files whose work is on no trunk and whose card no acting agent holds *)
  lost : int;
  stolen : int;
  invariants : invariant list;
  expectations : (string * bool) list;  (** each expectation of the scenario, and whether it was met *)
}

val judge : Scenario.t -> Scenario_run.t -> Scenario_facts.t -> blobs:(Scenario_agent.write * string) list -> cpu:float -> t
(** [blobs] gives each write the blob name of its text; [cpu] is the processor seconds the scenario cost. *)

val failed : t -> string list
(** The invariants that did not hold, each with its first detail. *)

val to_json : t -> Jx.t

val row : t -> string
(** One row of the baseline table, in Markdown. Its targets cell names every expectation the run did not meet, so a
    target seen to fail says which one it was. *)

val header : string
(** The header of that table. *)
