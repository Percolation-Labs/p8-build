(** A stage is one step of a build. It has a name, it either gates the build or only reports, and it runs. *)

type status = Pass | Fail | Skip
type outcome = { status : status; summary : string; detail : string list }
type t = { name : string; gates : bool; run : report list -> outcome }
(** [run] is given the reports of the stages that ran before it in the same build, oldest first. *)

and report = {
  stage : t;
  outcome : outcome;
  seconds : float;  (** seconds on the clock *)
  cpu : float;
      (** processor seconds: this program's and those of the commands the stage waited for. The clock counts the
          time other work on the machine took as well, so speed is judged on this *)
}

val pass : ?detail:string list -> string -> outcome
val fail : ?detail:string list -> string -> outcome
val skip : string -> outcome

val run : ?earlier:report list -> t -> report
(** Time the stage, on the clock and on the processor. An exception raised by the stage is a Fail, never a crash. *)

val tick : float
(** The coarsest tick a processor clock is read in, one hundredth of a second: what [Unix.times] counts in on
    darwin-arm64. Linux answers finer. Anything that judges a processor reading against a floor uses this. *)

val cpu_word : ?unit:string -> ran:bool -> float -> string
(** Pure. A processor reading as it is printed. A stage that ran ([ran]) and read under one {!tick} prints
    [<0.01c], because on a clock of that tick real work reads as none; above a tick it prints two decimals, and a
    stage that did not run prints [0.00c]. [unit] is the letter after the figure, ["c"] in the table of stages and
    ["s"] in the words of a build. *)

val processor : unit -> float
(** Processor seconds this program and the commands it has waited for have spent so far. *)

val times : seconds:float -> cpu:float -> string
(** The two times in words, as the last line of a build gives them: ["1.00s clock, 0.62s cpu"]. *)

val skipped : t -> string -> report

val line : report -> string
(** One line for the terminal: name, PASS, FAIL or SKIP, the seconds on the clock, the seconds on the processor
    marked [c], role and summary. *)

val word : status -> string

val gate_failed : report list -> string list
(** Names of the gating stages that failed. *)

val markdown : report list -> string
(** The same table for a job summary, with a column for each of the two times. *)
