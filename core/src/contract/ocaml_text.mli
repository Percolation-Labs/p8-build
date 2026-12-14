(** OCaml source read from its text alone, with no compiler. Pure. It gives what the check needs of an [.ml] file: its
    string literals, and the length and the branches of its top-level functions. *)

type literal = { line : int; text : string  (** as written, its escapes not read *) }

type func = {
  first : int;  (** the line the binding starts on, from 1 *)
  name : string;
  lines : int;  (** from the [let] to its last line that is not blank *)
  branches : int;
}

type t = {
  blanked : string;  (** the source with every comment and literal turned to spaces, its line breaks kept *)
  literals : literal list;
  env : string list;  (** the environment variables read or set by a literal name, with [Sys.getenv] and its like *)
}

val read : string -> t

val functions : t -> func list
(** Every top-level [let] or [let rec] and each [and] that follows it, in the order of the source. A function runs to
    the line before the next top-level keyword at the start of a line.

    A branch is an arm of a [match], a [function] or a [try] and each [if]. An or-pattern is one arm, and a bar in a type
    opens none. What this cannot see: a [let] indented inside a module or a class, a [let] that binds a pattern, and [&&]
    or [||] as branches. *)
