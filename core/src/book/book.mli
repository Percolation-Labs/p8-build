(** The book: Markdown chapters regenerated from the schematic and from Git history. Nothing here is written by hand. *)

type chapter = { file : string; title : string; body : string }

val schematic_chapter : Schematic.t -> chapter
val clauses_chapter : Schematic.t -> Clause.state -> chapter
(** Live clauses grouped by prefix. A prefix that belongs to a module of the schematic carries its name. *)

val stories_chapter : Clause.state -> chapter
(** Acceptance stories: live clauses whose prefix is STORY or ACC. *)

val by_prefix : Clause.t list -> (string * Clause.t list) list
(** Group a list sorted by id into (prefix, clauses), keeping the order. *)

val chapters : ?head:string -> ?more:chapter list -> ?own:(Clause.t -> bool) -> Schematic.t -> Clause.state -> chapter list
(** All chapters, an index first: the schematic, the clauses and the stories, then [more] in the order given. The
    index lists every chapter after it. [head] is the commit the book was compiled from. [own] says which clauses
    are this project's: a clause it refuses, live or superseded, is in no chapter. Without it every clause is kept. *)

val decisions_chapter : Git.commit list -> chapter
(** The Decisions chapter of a history, as {!Decisions.chapter} writes it. Commits oldest first. Its file is
    [04-decisions.md], so it is given to {!chapters} as [more]. *)

val own_clauses : name:string -> Decisions.project list -> (string * string list) list -> Clause.t -> bool
(** Pure. Whether a clause belongs to the project called [name], by {!Decisions.project_of}. The list of pairs is
    what {!Git.touched} gives: a commit's full hash and its files. The clause's commit is found by its short hash;
    when it is not in the list the rule is asked without paths. The result is the [own] of {!chapters}. *)

val projects : string -> Decisions.project list
(** The projects tracked in the repository at the given folder ({!Git.project_roots}), each read from its own
    schematic. A project whose schematic does not load is left out. *)

val write : dir:string -> chapter list -> unit
(** Replace the chapters in [dir]. Creates the folder if needed. *)
