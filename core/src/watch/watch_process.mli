(** What a listener needs of the machine it runs on for as long as it lives. *)

val give_up_dead_connections : Project.t -> unit
(** Set, for every Git process started after this, the limits at which it gives up a connection nobody answers. What a
    person set in the environment or in Git is kept. *)

val alone : Project.t -> name:string -> bool
(** Take the lock of this name in this clone, held until the process ends. False when another listener has it. *)
