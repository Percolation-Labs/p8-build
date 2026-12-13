(** The motifs as the page replays them: each instance with its steps, and for each step its time, its agent, the
    modules it lights, the asks it draws and a sentence that says what it meant. The sentences are written here, from
    the record, so the page writes no words of its own about what happened.

    Pure. *)

val json : term_minutes:int -> Motif.instance list -> Jx.t
(** Pure. Every motif of {!Motif.kinds} with its id, name and instances, oldest first. [term_minutes] is the lease
    term the instances were found with, which the sentences name. *)

val duration : float -> string
(** Pure. Minutes as a person reads them: [12 min], [4 h 52 min]. *)
