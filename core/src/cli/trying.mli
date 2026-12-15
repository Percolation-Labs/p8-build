(** [p8b try]: a command run in a view outside the shared folder, the last commit with everyone's finished files and
    the card's copies laid over it, so any tool runs on the whole; where the project holds the tool, its own p8 first. *)

val main : string list -> int
(** [p8b try <card> --agent A [-- COMMAND...]]: ends as the command ends; with none, prints where the view is. *)
