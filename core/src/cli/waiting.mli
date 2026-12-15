(** [p8b open --wait] and [--look]: wait for files and cards refused, woken when this clone's board or origin's moves
    or a holder's lease runs out. It says what it waits for: another card's open copy of a file, or a card in hand and
    the contracts it holds; and it names two cards that wait on each other, with the one that gives way. *)

type wait = Copy of string | Contract of string list

val main : string list -> int
(** [p8b open <card> <thing>... --agent A --wait [--every S] | --look]: 0 free, 3 still held, saying why. Without
    either, {!Opening.main}. *)
