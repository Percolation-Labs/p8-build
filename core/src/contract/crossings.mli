(** The topology against the code: every crossing of a module's boundary that the code shows must be drawn. Pure.

    A thing (a ref, a file, a setting, an environment variable, a command, a type) has exactly one owner module. Any other
    module that names it has an edge to it. A thing that two modules name and the schematic does not draw is a hole, as a
    file in no module is. Culture (the toolchain, style, format) is not drawn, and what only one module names is its own
    business. Order, time and what an edge does to its thing cannot be seen in names, so they are not judged here. *)

val drawing : Schematic.t -> string list
(** Things and edges that name what is not drawn, or say what an edge cannot. Each is about the schematic itself. *)

val undrawn : Schematic.t -> settings:string list -> Facts.source list -> (string * string) list
(** Each crossing these sources show that the schematic does not draw, as the first file that shows it and what is
    missing. [settings] are the keys a project can set, such as [flow.agents]. A test names what it likes: it builds a
    world to run a module in. *)
