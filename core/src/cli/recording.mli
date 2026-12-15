(** What the record holds of a card's work on the trunk. A commit is recorded on the board before it moves the trunk,
    and a card closes only on work the record holds a verification of. An event is matched to a trunk commit by the
    hash it names, or, once p8 follow or a host's rebase made it again under a new hash, by Git's patch id. *)

val mine : Project.t -> string -> (string * string) list
(** A card's commits on the trunk, oldest first: each full hash with the short one people are shown. *)

val refuse_unverified : Project.t -> string -> string -> Git.event list -> unit
(** [refuse_unverified p card agent events]: stop when the last commit of the card on the trunk has no verification of
    the card at it or at a commit after it, so a card never closes on work nobody verified. *)
