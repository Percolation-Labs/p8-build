(** The founding of a project, as the first cards on its board: brief, settings, soft contracts, schematic,
    interfaces, the person's acceptance, first cards. Each says what to do and what closes it. *)

val cards : unit -> Jx.t list
(** The cards, in order, as the schematic of a project started from a name alone draws them. *)

val is_founding : Jx.t list -> bool
(** Whether these are the cards of a project started from a name alone, before its building cards were cut. *)

val replace_all : sub:string -> string -> string -> string
(** Pure. [replace_all ~sub by s]: every [sub] in [s] made [by], as Python's str.replace. *)
