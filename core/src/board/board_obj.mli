(** A board commit made from a parent and the files it changes: the pure edit of {!Board_tree} made at each folder a
    change reaches, with {!Board_git} reading and writing the trees, so every folder on a changed path is written again
    and nothing else is read or written. *)

val ident : string -> float -> string
(** [ident who now]: [who <who@p8.local> seconds +0000], as tools/p8lib writes an agent. *)

val tree : string -> base:string option -> Board_tree.edit list -> (string, string) result
(** [tree dir ~base edits]: the tree [base], none for an empty one, with these edits made. *)

val commit :
  string -> parent:string option -> edits:Board_tree.edit list -> ident:string -> string -> (string, string) result
(** [commit dir ~parent ~edits ~ident message]: a commit on [parent] whose tree is the parent's with [edits] made.
    [ident] is the author and committer line after the word, as {!Board_git.write_commit} takes it. No ref moves. *)
