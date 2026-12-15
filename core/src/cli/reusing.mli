(** A clause id is spent once: a message may not introduce one this trunk or origin's ever did, unless it supersedes it, nor one twice. *)

val in_order : string -> string
(** The message with each Supersedes line whose id it also introduces put just above that clause. *)

val reused : string -> string -> string list
(** [reused top message]: one line for each id the message may not introduce, naming the next free one. *)

val lines_of : string -> string list * string list
(** The ids a message introduces, and those it retires. *)

val split_end : string -> string list
(** The blocks of a log written with [%n==END==]. *)
