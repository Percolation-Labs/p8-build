(** The one place the board talks to the repository on this machine, by plumbing alone: no working file, index or
    checkout takes part. Objects and refs are read through the one reader of {!Board_store} and written by it with no
    start of Git; only a move of a ref, and the history questions a replay asks, start Git. Each value parses what came
    back, where it comes in, into {!Board_tree} values and the records below, and decides nothing. An error says what
    was asked and what came back. Every path is from the top of the repository, whichever folder of it [dir] is.
    Talking to origin is {!Board_reach}'s. *)

val board : string
(** [refs/heads/p8-board], the record. *)

val remote : string
(** [refs/remotes/origin/p8-board], origin's record as the last fetch saw it. *)

val signal : string
(** [refs/heads/p8-now], the signal branch of this clone. *)

val signal_remote : string
(** [refs/remotes/origin/p8-now], origin's signal branch as the last fetch saw it. *)

val git : string -> string list -> (Proc.output, Proc.failure) result
(** [git dir args]: one start of Git in [dir]. What Git printed is in the [Ok]; a Git that failed is the [Error], with
    its own words in {!Proc.failure.printed} for the few reads that mean to look at them. *)

val says : string -> string -> bool
(** Pure. [says text words]: whether [words] stand anywhere in [text], as Git's answers are read. *)

val tip : string -> string -> (string option, string) result
(** [tip dir ref]: the commit a ref points at, none when there is no such ref, an error when Git could not tell
    or the ref names a commit Git cannot read. *)

val tree_of : string -> string -> (string, string) result
(** [tree_of dir commit]: the tree a commit holds. *)

val blob_at : string -> string option -> string -> (string option, string) result
(** [blob_at dir commit path]: the blob a path, from the top of the repository, holds at a commit; none for no commit
    or no such path, an error when Git could not tell. *)

val cat : string -> string -> (string, string) result
(** [cat dir hash]: the contents of one object. *)

val write_blob : string -> string -> (string, string) result
(** [write_blob dir contents]: the hash of a blob holding [contents], written into the object store. *)

val read_tree : string -> string option -> (Board_tree.entry list, string) result
(** [read_tree dir tree]: the entries one tree holds directly, none for no tree. *)

val folder_at : string -> string -> string -> (Board_tree.entry list, string) result
(** [folder_at dir commit folder]: the entries one folder of a commit holds directly, each named within the folder;
    none when the commit has no such folder. *)

val write_tree : string -> Board_tree.entry list -> (string, string) result
(** [write_tree dir entries]: the hash of a tree holding exactly these entries, in any order, written into the object
    store. *)

type commit = { tree : string; parent : string option; ident : string; message : string }
(** A commit to write. [ident] is the author and committer line after the word, as Git writes it:
    [name <mail> seconds zone]. [message] is kept byte for byte. *)

val write_commit : string -> commit -> (string, string) result
(** [write_commit dir c]: the hash of the commit object [c], written into the object store. No ref moves. *)

type swap = Swapped | Lost  (** another writer moved the ref first *)

val swap : string -> string -> next:string -> was:string option -> (swap, string) result
(** [swap dir ref ~next ~was]: [ref] moves to [next] only if it still is [was], none meaning it must not exist yet.
    [Lost] when it is no longer [was] or another writer holds it locked; an error when Git refused for any other
    reason. *)

type stored = { author : string; message : string }
(** A commit object as Git keeps it: its author line after the word, and its message, both byte for byte. *)

val read_commit : string -> string -> (stored, string) result
(** [read_commit dir hash]: the commit object [hash] as Git keeps it. *)

type diff = { path : string; before : string option; after : Board_tree.change }
(** One file a commit changes against its parent: the blob it was, none when it is new, and what the commit did. *)

val diff : string -> string -> (diff list, string) result
(** [diff dir commit]: every file the commit changes, against its parent or, for a commit with none, all it holds. *)

val reaches : string -> from:string -> back_to:string -> (bool, string) result
(** [reaches dir ~from ~back_to]: whether [back_to] is [from] or one of its twenty newest first parents, read through
    the reader with no start of Git. False says only that it was not seen there: {!is_ancestor} answers for the
    whole history. Where only this clone moved, as after its own event, this alone answers. *)

val merge_base : string -> string -> string -> (string option, string) result
(** [merge_base dir a b]: their newest common commit, none when they share no history. *)

val is_ancestor : string -> string -> string -> (bool, string) result
(** [is_ancestor dir a b]: whether [a] is [b] or comes before it. *)

val commits_since : string -> base:string option -> string -> (string list, string) result
(** [commits_since dir ~base tip]: the commits [tip] has and [base] has not, oldest first; all of them for none. *)
