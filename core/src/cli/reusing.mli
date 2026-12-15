(** A clause id is spent once: a message may not introduce one this trunk or origin's ever did, unless it supersedes it, nor one twice. *)

val in_order : string -> string
(** The message with each Supersedes line whose id it also introduces put just above that clause. *)

val reused : string -> string -> string list
(** [reused top message]: one line for each id the message may not introduce, naming the next free one. *)
