(** The stages of a build, wired to one project. *)

type options = {
  pack_name : string option;  (** overrides the pack named in the settings *)
  book_dir : string option;  (** default [<project>/.p8/book] *)
  print_book : bool;  (** print the chapters and write nothing *)
  site_dir : string option;  (** default [<project>/.p8/site] *)
}

val check : Project.t -> options -> Stage.t
val test : Project.t -> options -> Stage.t
val faults : Project.t -> options -> Stage.t
val trunk : Project.t -> options -> Stage.t
(** Counts the merges this build covers and, when a gate failed, traces the break. See {!Trunk}. *)

val book : Project.t -> options -> Stage.t
val db : Project.t -> options -> Stage.t

val site : Project.t -> options -> Stage.t

val all : Project.t -> options -> Stage.t list
(** In build order: check, test, faults, trunk, book, db, site. *)

val find : string -> Project.t -> options -> Stage.t option
