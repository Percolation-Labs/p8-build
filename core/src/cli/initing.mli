(** [p8b init]: a project made in a folder, from a name alone with its founding as the first cards, or with its
    modules known; the modules added at the card 4-schematic; the founding shown and accepted by name ({!Accepting});
    and, with no folder, the board brought in step with the schematic and the guard installed ({!Boarding}). What
    only the language knows, the code a project starts with, the Python pack gives. *)

val prefixes : string list -> (string * string) list
(** Pure. Each module with its clause prefix: its first three capitals, made unique, the design modules keeping theirs. *)

val usage : string * string

val main : string list -> int
(** [p8b init [DIR [--package NAME] [--modules a,b,c] [--accept [NAME]]] --tool HOME --entry P8]: 0 when it was done,
    1 with why on the error stream, 2 for words it cannot read. *)
