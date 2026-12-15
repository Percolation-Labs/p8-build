(** [p8b claim]: a claim, or with [--module M --why W] an extension, of a card. The card's own checks come first (the
    founding is accepted, the card is not done, the extension is of a card the agent holds and a module that is
    drawn), {!Asking} decides and writes the lease, and a granted claim ends with the box and what the card says. *)

val upto : string -> string list -> string list
(** Pure. The ids up to and with the one given; all of them when it is not there. *)

val ids : Project.t -> string list
(** The ids of the cards the schematic draws, in order. *)

val founding : Project.t -> string list
(** The founding cards: every card up to the acceptance, then the one that cuts the first building cards. None when
    the schematic has no acceptance card. *)

val step_of : Card_types.handback -> string
(** Pure. The step the former holder last flashed, in the words the next agent is told it in. *)

val split : opts:string list -> flags:string list -> string list -> ((string * string) list * string list * Taking.ask, string) result
(** Pure but for reading the project. A command's own options and flags, and the rest read as {!Committing.ask_of} reads a card's ask. *)

val main : string list -> int
(** 0 granted, 1 refused by a rule of the card, 3 occupied, 2 for words it cannot read. *)
