(** What the code generated from the global types (core/types) is built on: reading a JSON value into a typed one,
    refusing a field that is missing, mistyped or unknown, and writing it back. Pure. Hand-written once, used by every
    generated type, so no other code reads or writes these shapes by hand. *)

type json = Yojson.Safe.t

type 'a conv = { read : json -> ('a, string) result; write : 'a -> json }
(** How one type is read from JSON and written to it. *)

type obj
(** One JSON object being read, with the name of the type it is read as, for the errors. *)

val string : string conv
val int : int conv
val float : float conv
(** Reads an int as the same float, and writes a float, so a whole number is [3.0] on every side. *)

val bool : bool conv
val list : 'a conv -> 'a list conv

val conv : what:string -> (obj -> ('a, string) result) -> ('a -> (string * json) list) -> 'a conv
(** Pure. The conv of a record type named [what], from how it reads the fields of an object and which it writes. *)

val only : obj -> string list -> (unit, string) result
(** Pure. An error naming the first field of the object that is not one of these. *)

val required : obj -> string -> 'a conv -> ('a, string) result
(** Pure. The field, which must be there and not null. *)

val optional : obj -> string -> 'a conv -> ('a option, string) result
(** Pure. The field, or none when it is left out. *)

val nullable : obj -> string -> 'a conv -> ('a option, string) result
(** Pure. The field, none when it is null. It must be there. *)

val put : string -> 'a conv -> 'a -> (string * json) list
(** Pure. The field as written. *)

val put_optional : string -> 'a conv -> 'a option -> (string * json) list
(** Pure. The field as written, or nothing when there is none. *)

val put_nullable : string -> 'a conv -> 'a option -> (string * json) list
(** Pure. The field as written, or null when there is none. *)
