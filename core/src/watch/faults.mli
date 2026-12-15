(** The fault lines of the board: everything that waits on somebody or that nobody can trust, so no flag waits on
    someone's memory. [p8 status], [p8 board] and the state file print them as they stand here. *)

val lines : Moment.t -> Folder.t -> Needs.t list -> string list
(** One line for each module with files edited in place in the shared folder, each card in hand past [flow.card_minutes],
    each open card nobody took in that time, each waiting card whose wait is over and each file with needs nobody took
    in that time, and one when the newest verification took more than [testing.local_budget_secs]. A parked card is on
    none of them. Reads what each card in hand has open in the scratch space of this clone. *)

val fresh : Git.event option -> bool
(** Pure. Whether the shared folder may differ from the last read of it after this event, or for a command, which has
    none: a put, a commit, one taken back, a follow and an edit in place move it. *)
