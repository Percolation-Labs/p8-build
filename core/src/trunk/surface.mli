(** What a change can break: the tests a commit owes (its modules' and the stories that declare them on their first
    line, [# covers: a, b]), and at a delivery those of the modules one arrow away that use a module whose face it
    moved. A test that passed here on the same content (itself, its support, the modules it reaches and the core) is
    not run again. The trunk build runs everything and is the net. *)

type tier = Commit | Delivery

type plan = {
  tests : string list;  (** to run *)
  known : string list;  (** passed already on the content they would run on now *)
  keys : (string * string) list;  (** the name of that content, for each test of either *)
  reach : string list;  (** the modules whose tests the change owes *)
}

type given = {
  files : (string * string) list;  (** every file of the commit, from the project's root, with its blob *)
  raw : Jx.t;  (** the schematic the commit holds *)
  known : string -> bool;  (** whether a test passed here on the content of this name *)
  declared : (string * string list) list;  (** what each test file declares on its first line *)
  entry : string option;  (** the tool's entry, when the project holds the tool *)
}

val decide : tier -> string list -> given -> string list option -> plan
(** Pure. The plan for the paths a change touched and, at a delivery, the modules whose face it moved. *)

val moved_faces : Jx.t -> string list -> head:(string * string) list -> base:(string * string) list -> string list
(** Pure. The modules of every changed file but a note and an [.ml] kept on both sides with its [.mli]. *)

val told : plan -> string -> string
(** Pure. How many tests ran and what they said, how many stood already, and for which modules. *)

type repo = { top : string; prefix : string; former : string list; p8dir : string }
(** The repository's top, the project's folder in it (["sub/"] or [""]), where it lived before, and .git/p8. *)

val planned : repo -> ?entry:string -> ?since:string -> tier -> string -> plan
(** The plan for one commit, read from Git. [since] is where a replay's change starts; then no earlier pass stands. *)

val remember : repo -> plan -> string -> unit
(** Keep the content each test of a passing run ran on, with what it said. *)

val standing : repo -> ?entry:string -> string -> string -> string option
(** What a module's own tests said when they last passed here on the content they would run on now, or None. *)
