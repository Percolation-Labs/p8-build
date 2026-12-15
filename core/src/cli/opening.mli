(** [p8b open], [p8b open --close], and what [p8b put], [try] and [open --wait] read: a card's files copied into its
    scratch space once the lease grants them, and given back. The tool's [p8 open], [try] and [put] are these. *)

type t = { a : Taking.ask; paths : string list;  (** each once, as one form names it *) flags : string list; every : float; command : string list  (** what follows [--] *) }

val usage : (string * string) list
val parse : string list -> (t, string) result
(** Pure but for reading the project. [<card> <path>... --agent A [--wait] [--look] [--close] [--every S] [-- COMMAND...]] with the options of {!Committing.ask_of}. *)

val asked : ?later:bool -> Taking.ask -> string list -> string
(** Ask {!Asking} with these words, as this agent and card: what it said, kept back when [later]. A refusal is printed and ends the command with its status. *)

val files : string list -> string list
val quoted : string -> string
val module_of : Taking.ask -> string -> string option
val derived : Taking.ask -> string -> string option
(** The command that rebuilds a derived file, as its module's entry declares it; none for a file written by hand. *)

val changed : Taking.ask -> string list
(** Every changed file of the shared folder, as git status names it. *)

val refuse : Taking.ask -> string list -> ?why:string -> string -> 'a
(** Print the lines, record them as a refused put, say why nothing was done, and end with status 4. *)

val in_no_module : Taking.ask -> string list -> string list
val ended : (unit -> unit) -> int
val main : string list -> int
(** [p8b open <card> <path>... --agent A [--close]]: 0 opened or closed, 1 refused by a rule of the card, 3 occupied, 4
    a path no card can hold. With [--file] or [--contract], the lease alone, as {!Asking} asks it. *)
