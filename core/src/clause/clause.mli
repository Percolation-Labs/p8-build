(** Clauses are lines in commit messages. [Clause: ID: text] introduces one, [Supersedes: ID] retires one. Pure. *)

type t = { id : string; text : string; commit : string  (** short hash of the commit that introduced it *) }
type line = Introduces of string * string | Retires of string

val parse_line : string -> line option

type state = { live : t list; dead : t list }
(** Both lists are sorted by id, with [STK-2] before [STK-10]. *)

val of_commits : (string * string) list -> state
(** Fold over (hash, message) pairs, oldest first. A clause introduced again replaces the earlier text.
    Retiring an id that is not live does nothing. *)

val prefix : string -> string
(** ["STK-2"] is ["STK"]. An id with no dash is its own prefix. *)

val named_in : string -> string list
(** Every clause id a text names, as a test does that guards one: [HOLD-8] in ["With HOLD-8, ..."]. *)

val is_story : t -> bool
(** An acceptance story: the prefix is STORY or ACC. *)

val compare_id : string -> string -> int
