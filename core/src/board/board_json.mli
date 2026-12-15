(** JSON written byte for byte as Python's [json.dumps(value, sort_keys=True)] writes it, so a blob or an event made
    here hashes the same as one tools/p8lib makes: keys sorted, non-ASCII escaped as [\uXXXX], floats as Python's
    [repr]. *)

val line : Jx.t -> string
(** [json.dumps(v, sort_keys=True)]: one line, items separated by [", "]. How an event sits in a commit body. *)

val pretty : Jx.t -> string
(** [json.dumps(v, sort_keys=True, indent=1)], with no newline at the end. How a card file is written. *)

val in_order : int -> Jx.t -> string
(** [json.dumps(v, indent=n)] of an ASCII value: keys in the order they stand, with no newline at the end. How the
    schematic is written. *)
