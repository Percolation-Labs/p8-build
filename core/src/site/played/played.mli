(** The edges of the schematic as the page plays them. An edge runs from a module to a thing it reads, writes or runs,
    or to a module it hands a value of a global type. Choosing an edge on the page shows the global type it names and
    plays sample values of it, generated from the type's definition by the build, never by a model.

    The types module defines no global type the core can read yet, so every type is written with no definition and
    no samples, and the page says so.

    Pure. *)

type edge = {
  from_ : string;
  to_ : string;  (** a module, or a thing named by what it is and its name, as [type Event] or [ref p8-board] *)
  does : string option;  (** read, write or run, for an edge to a thing *)
  carries : string option;  (** the global type handed over, for an edge to a module *)
}

type thing = { id : string; owner : string; about : string }
(** A shared thing with the one module that owns it. *)

val of_schematic : Jx.t -> (edge list * thing list, string) result
(** Pure. The edges and the things of the schematic file as read. A schematic that draws none has none; an edge with
    no [from] or [to], or a thing with no [id] or [owner], is an error that names it. *)

val type_named : things:thing list -> edge -> string option
(** Pure. The global type an edge names: the type it carries, or the type that is the thing it reaches. *)

val json : edge list * thing list -> Jx.t
(** Pure. Each edge with its ends, what it does or carries, the thing it reaches, and [type]: none when it names no
    global type, else the type's [name], its [definition] and its [samples], which are null and empty until the
    types module defines it. *)
