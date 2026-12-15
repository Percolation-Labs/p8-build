(** The commands that only read and tell a person what they read: who, hear, settings and clauses. p8 passes its words
    on to them and prints the answer. *)

val usage : (string * string) list
(** Each command with its words, as the usage of p8b lists them. *)

val knows : string list -> bool
(** Pure. Whether these words ask for one of them. [who] is one with [--plain]: without it the tool is answered in JSON. *)

val message : Git.event -> string
(** Pure. One message of the record as a line: the time, the kind, who said it, the text and every other field as JSON. *)

val clauses : Project.t -> string option -> (string list, string) result
(** Every live clause of the project, or of one module or prefix, as a line, those no test names marked
    [  [no test names it]], and the count last. *)

val main : string list -> int
(** Run the command the words name: 0, 1 when it could not be answered, or 2 when the words are not its own. *)
