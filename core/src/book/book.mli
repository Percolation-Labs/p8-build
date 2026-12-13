(** The registered stage summary reports a count, never a local output path: summaries are published on the site. *)

(** The book: Markdown chapters regenerated from the schematic and from Git history. Nothing here is written by hand. *)

type chapter = { file : string; title : string; body : string }

val schematic_chapter : Schematic.t -> chapter
val clauses_chapter : Schematic.t -> Clause.state -> chapter
(** Live clauses grouped by prefix. A prefix that belongs to a module of the schematic carries its name. *)

val stories_chapter : Clause.state -> chapter
(** Acceptance stories: live clauses whose prefix is STORY or ACC. *)

val by_prefix : Clause.t list -> (string * Clause.t list) list
(** Group a list sorted by id into (prefix, clauses), keeping the order. *)

type founding = {
  brief : string;  (** the first paragraph of the README as committed at the founding *)
  by : string;  (** who accepted the founding, from the message of kind [accepted] on the record *)
  at : float;  (** when that message was recorded *)
  words : string;  (** its text *)
  status : string;  (** the schematic's status, which says who signed off and when *)
  commit : string;  (** short hash of the commit that closed the founding *)
  decided : Decisions.t list;  (** the decisions made up to that commit, the founding pull request's *)
}

val founding_chapter : ?founding:founding -> Decisions.t list -> chapter
(** Pure. The first chapter, [01-founding.md]. With a founding: the brief, who accepted it and when, the schematic's
    status and the decisions of the founding, each written as the Decisions chapter writes it. Without one the
    chapter says plainly that the project has no recorded founding and starts from the first decision of the
    history given, oldest first. *)

val first_paragraph : string -> string
(** Pure. The first paragraph of a README that is not a heading, on one line. *)

val founding_of : string -> events:Git.event list -> status:string -> Git.commit list -> founding option
(** The founding of the project at a folder: the first message of kind [accepted] among the board's [events], the
    last commit of the trunk (given oldest first) that carries the card that message names, the README at that
    commit and the decisions up to it. None when the record holds no acceptance, or no commit of that card. *)

val chapters : ?head:string -> ?first:chapter list -> ?more:chapter list -> ?own:(Clause.t -> bool) -> Schematic.t -> Clause.state -> chapter list
(** All chapters, an index first: [first], then the schematic, the clauses and the stories, then [more]. The
    index lists every chapter after it. [head] is the commit the book was compiled from. [own] says which clauses
    are this project's: a clause it refuses, live or superseded, is in no chapter. Without it every clause is kept. *)

val decisions_chapter : Git.commit list -> chapter
(** The Decisions chapter of a history, as {!Decisions.chapter} writes it. Commits oldest first. Its file is
    [05-decisions.md], so it is given to {!chapters} as [more]. *)

val own_clauses : name:string -> Decisions.project list -> (string * string list) list -> Clause.t -> bool
(** Pure. Whether a clause belongs to the project called [name], by {!Decisions.project_of}. The list of pairs is
    what {!Git.touched} gives: a commit's full hash and its files. The clause's commit is found by its short hash;
    when it is not in the list the rule is asked without paths. The result is the [own] of {!chapters}. *)

val projects : string -> (Decisions.project list, string) result
(** The projects tracked in the repository at the given folder ({!Git.project_roots}), each read from its own
    schematic. A project whose schematic does not load is left out. An error when Git cannot list them. *)

val write : dir:string -> chapter list -> unit
(** Replace the chapters in [dir]. Creates the folder if needed. *)
