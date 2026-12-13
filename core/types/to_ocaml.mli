(** The OCaml of the global types: one record or variant for each definition, with [<name>_conv], [<name>_of_json]
    and [<name>_to_json] built on [Types_codec]. Pure: definitions in, source text out. *)

val ml : Idl.def list -> string
(** Pure. The implementation. *)

val mli : Idl.def list -> string
(** Pure. The interface, every type and value documented. *)
