(** The founding shown in one screen and accepted by name: the brief, the settings that differ from the defaults,
    the beliefs and refusals, the language, the modules and arrows, and the operations of each interface. *)

val schematic : string -> Jx.t
(** The schematic of the project at a folder; a folder with none, or one that is not JSON, stops with what to do. *)

val asked : string -> string -> (string * Jx.t) list -> Jx.t
(** [asked root verb more]: what the Python pack answers to a verb about the project at [root], with these fields
    added to the request; the command stops when it cannot answer. *)

val accept : root:string -> name:string -> put:(Project.t -> (string * string) list -> unit) -> unit
(** Show the founding; with a name, record on the board that this person accepts it, then put the schematic with its
    status saying who and when. *)
