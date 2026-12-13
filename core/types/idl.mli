(** The definition language of the global types, read from a [.types] file. Pure: text in, definitions out. *)

type base = String | Int | Float | Bool | Named of string  (** a primitive, or a type defined earlier in the file *)

type ty = { base : base; listed : bool }  (** [listed] for [list base] *)

type presence =
  | Required  (** always there *)
  | Optional  (** left out when there is none *)
  | Nullable  (** always there, null when there is none *)

type field = { name : string; ty : ty; presence : presence; doc : string list }
type record_ = { rname : string; rdoc : string list; fields : field list }
type case = { cname : string; cfields : field list }

type def =
  | Enum of { ename : string; edoc : string list; values : string list }
  | Record of record_
  | Tagged of { tname : string; tdoc : string list; tag : string; common : field list; cases : case list }
      (** one JSON object whose [tag] field names the case; the common fields and the case's fields sit beside it *)

val parse : string -> (def list, string) result
(** Pure. Every definition of a [.types] file in order, or the first line that is not understood, with its number. A
    name used as a type must be defined above its use. *)

val def_name : def -> string
(** Pure. The name a definition gives its type. *)
