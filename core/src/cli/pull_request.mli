(** [p8b pr]: deliver the newest verified commit on main, with every commit before it, as the branch [pr/<name>], its
    message carrying the decision. Commits made after it wait for the next round. *)

val main : string list -> int
(** [main words]: [<name> --title "ADR: ..." --body <file>]. A title that does not start with [ADR: ], a description
    file that is not there or leaves one of the four ADR sections empty, and a main whose newest verified commit is
    already on origin or that has none are refused with status 1, and nothing is delivered. Otherwise the decided commit
    is pushed to origin (made locally with no origin), the address or the Git steps that land it are printed, and the
    event pr is written to the board. *)

val gaps : string -> string list
(** Pure. The ADR sections a description lacks, then those it has with no text under them. *)

val with_decision : string -> string -> string
(** Pure. [with_decision message block]: the message with the decision block added, before its trailers when its last
    paragraph is trailers. *)

val next_step : string -> string -> string
(** Pure. [next_step origin branch]: the page that opens the pull request on GitHub, or the plain Git steps that land
    the branch on any other origin. *)
