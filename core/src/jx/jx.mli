(** Small readers over Yojson values. A missing or mistyped field is None or the default, never an exception. *)

type t = Yojson.Safe.t

val parse : string -> (t, string) result
val field : t -> string -> t
(** [field j k] is the value at key [k], or [`Null] when [j] is not an object or has no such key. *)

val str_opt : t -> string -> string option
val str : ?default:string -> t -> string -> string
val int_opt : t -> string -> int option
val float_opt : t -> string -> float option
(** Reads an int or a float. *)

val bool : ?default:bool -> t -> string -> bool
val list : t -> string -> t list
val strings : t -> string -> string list
val to_line : t -> string
(** One line of JSON, no newline. *)
