(** The book: Markdown chapters regenerated from the schematic and from Git history. Nothing here is written by hand. *)

type chapter = { file : string; title : string; body : string }

val schematic_chapter : Schematic.t -> chapter
val clauses_chapter : Schematic.t -> Clause.state -> chapter
(** Live clauses grouped by prefix. A prefix that belongs to a module of the schematic carries its name. *)

val stories_chapter : Clause.state -> chapter
(** Acceptance stories: live clauses whose prefix is STORY or ACC. *)

val by_prefix : Clause.t list -> (string * Clause.t list) list
(** Group a list sorted by id into (prefix, clauses), keeping the order. *)

val chapters : ?head:string -> Schematic.t -> Clause.state -> chapter list
(** All chapters, an index first. [head] is the commit the book was compiled from. *)

val write : dir:string -> chapter list -> unit
(** Replace the chapters in [dir]. Creates the folder if needed. *)
