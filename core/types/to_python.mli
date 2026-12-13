(** The Python of the global types: a frozen dataclass or an enum for each definition, read and written by
    [p8lib.types.codec]. Pure: definitions in, source text out. *)

val source : from:string -> Idl.def list -> string
(** Pure. The module, with [from] named in its header as the file it was generated from. *)
