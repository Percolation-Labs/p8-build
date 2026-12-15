(** [p8b put]: every open file of a card that differs from the shared one lands in the shared folder in one step, all
    or nothing, once the card holds each file, each module and each contract it changes, and no cap or reader of the
    project would refuse it. *)

val mli_names : string -> (string * string) list
(** Pure. Every value, type, exception and module an interface declares, by kind and name, with its declaration,
    comments left out and spaces folded, so a change to a comment is no change to the contract. *)

val broken : (string * string) list -> (string * string) list -> bool
(** Pure. [broken before after]: whether a name was removed or changed. One only added breaks nobody. *)

val main : string list -> int
(** [p8b put <card> --agent A]: 0 put, 1 nothing to put or a rule of the card, 3 a lease refused, 4 refused whole. *)
