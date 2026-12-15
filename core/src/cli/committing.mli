(** [p8b commit]: the files a card put inside its box, made into a commit beside the trunk in an index of its own,
    verified from a clean copy of itself with no lock held, recorded on the board, and only then the trunk, under
    [commit.lock]. A trunk that moved meanwhile takes the commit made again on its tip, verified again only when what
    landed meets it ({!Meeting}). A spent clause id ({!Reusing}) and a file it may not take ({!Taking}) stop it first. *)

val built : Project.t -> agent:string -> message:string -> string list -> string -> string
(** [built p ~agent ~message files before]: the commit of these files on [before] (forty zeros for none), in an index
    of its own that is gone after, so two commits made at once share nothing. *)

val main : string list -> int
(** [p8b commit <card> --agent A -m MESSAGE [--clauses C] [--no-verify] [--leave-unowned] [--no-cheap] [--tool DIR]
    [--entry P8] [--worked W]]: 0 when the trunk moved onto it; 1 with why on the error stream; 4 for a file it may
    not take and 5 for work that failed, with why on the output stream; 2 for words it cannot read. *)

val held : Taking.ask -> string * Card_types.card
(** The card, with the blob it was read from, when the agent has it in hand and it is not done; otherwise the command stops. *)

val ask_of : string list -> (Taking.ask, string) result
(** The words of [p8b commit] or [p8b done], read into what is asked. *)
