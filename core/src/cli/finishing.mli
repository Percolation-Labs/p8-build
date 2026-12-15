(** [p8b done]: close a card once a commit carries its Card line (or the schematic marks it [no_commit]), the record
    holds a verification at or after its last commit ({!Recording}), and its module's tests passed in a clean copy of
    the last commit, none skipped, unless something already settles them. Its open files are given up, and the
    clauses its commits added that no test names are named. [LIST-3] *)

val stranded : Project.t -> string -> 'a
(** Stop: what this command wrote did not reach origin ([why]), so it is not done; the events only this clone's board holds are named. *)

val main : string list -> int
(** [p8b done CARD --agent A --tool DIR --entry P8 [--worked W]]: 0 when the card closed; 1 with why on the error
    stream; 2 for words it cannot read. *)
