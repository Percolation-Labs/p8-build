(** Who owns a file, and what an import of it means, as the schematic says. Pure.

    A module lists a file by its full path, or the file sits under one of its home folders and the deepest home wins.
    Where a module is laid out as [<part>/interface.py] beside [<part>/_impl/], the first is what it publishes and the
    second is the home of what is built. *)

val declared : Schematic.t -> bool
(** Whether the schematic says which module owns which file. One that gives no module a file or a home does not, and
    then a module is the folder of its name under the package. *)

val claims : Schematic.t -> (string * string list * string list) list
(** Each module with its homes and the files it lists. *)

val owners : Schematic.t -> string -> string list
(** Every module that claims a file. One is right, none is a hole, two is a mistake. *)

val gated : Schematic.t -> string -> string option
(** The module a test file gates: the one whose home it sits in, or else the one that lists it. *)

val module_of : Schematic.t -> string -> string option
(** The module a source file belongs to. An interface a group holds, as the design does, describes the module whose
    implementation is beside it. *)

val target : Schematic.t -> string -> string option
(** The module an import lands in, given the path it names: a file, or a folder of the code. *)

val through_interface : Schematic.t -> string -> target:string -> bool
(** Whether an import of this path goes through what its module publishes. A module with no implementation home has
    nothing behind it to reach past, so it publishes its whole home. *)
