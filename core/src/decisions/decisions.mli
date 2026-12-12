(** Decisions: the chapter of the book that is read from decision blocks in commit messages, and the rule that says
    which project a clause belongs to. Pure: nothing here reads a file, runs Git or prints.

    A pull request is written at the grain of a decision. Its text is carried inside the message of the last commit
    of the pull request, as a block:

    {v
    Decision: <title>

    ## Context
    ...
    ## Decision
    ...
    ## Consequences
    ...
    ## Alternatives rejected
    ...

    Co-Authored-By: ...
    v}

    The block starts at the first line of the message that begins with [Decision: ] and has a title after it. It
    ends at the end of the message, less the trailer paragraphs: every paragraph at the very end of the message in
    which each line reads [Key: value] with a key of letters, digits and dashes ([Clause: ...], [Card: ...],
    [Co-Authored-By: ...]). Whatever the message says before the block, clause lines included, is not part of it. *)

type t = {
  title : string;
  context : string;
  decision : string;
  consequences : string;
  alternatives : string;  (** the section headed [## Alternatives rejected] *)
  commit : string;  (** short hash, seven characters, of the commit whose message carried the block *)
  time : float option;  (** when that commit was made, in seconds since the epoch, if the caller knows it *)
}
(** One decision. A section holds the text under its heading, trimmed, up to the next of the four headings. A
    section the block does not have is the empty string: history cannot be rewritten, so a block with a section
    missing is still a decision and {!missing} says what it lacks. Text between the title and the first of the four
    headings belongs to no section and is dropped. A heading that is not one of the four is ordinary text of the
    section it stands in. *)

val parse : ?time:float -> commit:string -> string -> t option
(** The decision carried by one commit message, or none when the message has no block. [commit] is the hash of the
    commit, full or short. Only the first block of a message is read. *)

val missing : t -> string list
(** The headings of the sections that are empty, in the order of the block: any of ["Context"], ["Decision"],
    ["Consequences"], ["Alternatives rejected"]. Empty for a complete decision. *)

val of_commits : Git.commit list -> t list
(** The decisions of a history. Commits are given oldest first, as {!Git.trunk} returns them, and the decisions come
    back in the same order. Each carries the time of its commit. *)

val chapter : t list -> string
(** The Decisions chapter as Markdown, in the order given. It opens with [# Decisions]. Each decision is an entry:
    [## <n>. <title>], a line with the commit and, when the time is known, the date as [YYYY-MM-DD] in UTC, then the
    four sections under [### Context], [### Decision], [### Consequences] and [### Alternatives rejected]. A missing
    section reads [_Not recorded._]. With no decisions the chapter says that history holds none. *)

(** {1 Clauses by project}

    One repository can hold several projects, each a folder with its own [.p8/schematic.json]. They share one
    history, so the book of one project must leave out the clauses of the others. *)

type project = {
  name : string;  (** the schematic's name *)
  root : string;  (** the project's folder relative to the top of the repository, [""] for the root project *)
  prefixes : string list;  (** the prefix of every module in the project's schematic *)
}

val project_of : ?paths:string list -> project list -> string -> string option
(** The name of the project a clause id belongs to. The rule, first match wins:

    + Exactly one project lists the prefix of the id ({!Clause.prefix}): the clause belongs to it. The schematic is
      the contract, so it is asked first, whatever files the commit touched.
    + [paths] is given, the files the introducing commit touched relative to the top of the repository: each path
      belongs to the project with the deepest root that holds it. If the paths that belong to any project all
      belong to the same one, the clause belongs to it.
    + Otherwise the clause belongs to the root project, the one whose root is [""].

    None only when the first two steps do not settle it and the list has no root project. *)
