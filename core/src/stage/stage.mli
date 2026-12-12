(** A stage is one step of a build. It has a name, it either gates the build or only reports, and it runs. *)

type status = Pass | Fail | Skip
type outcome = { status : status; summary : string; detail : string list }
type t = { name : string; gates : bool; run : report list -> outcome }
(** [run] is given the reports of the stages that ran before it in the same build, oldest first. *)

and report = { stage : t; outcome : outcome; seconds : float }

val pass : ?detail:string list -> string -> outcome
val fail : ?detail:string list -> string -> outcome
val skip : string -> outcome

val run : ?earlier:report list -> t -> report
(** Time the stage. An exception raised by the stage is a Fail, never a crash. *)

val skipped : t -> string -> report

val line : report -> string
(** One line for the terminal: name, PASS, FAIL or SKIP, seconds, summary. *)

val word : status -> string

val gate_failed : report list -> string list
(** Names of the gating stages that failed. *)

val markdown : report list -> string
(** The same table for a job summary. *)
