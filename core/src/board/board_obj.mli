(** The Git objects and refs the board is written with, by plumbing alone: blobs and trees are written into the
    object store, a commit is written as an object, and a ref moves only by compare-and-swap. No working file, index
    or checkout takes part. *)

val zero : string
(** The hash Git reads as no object: the old value of a ref that does not exist yet. *)

val board : string
(** [refs/heads/p8-board]. *)

val remote : string
(** [refs/remotes/origin/p8-board]. *)

val tip : string -> string -> string option
(** [tip dir ref]: the commit a ref points at, none when there is no such ref. *)

val blob_at : string -> string option -> string -> string option
(** [blob_at dir commit path]: the blob a path, from the top of the repository, holds at a commit. *)

val cat : string -> string -> string option
(** The contents of one object. *)

val write_blob : string -> string -> (string, string) result

val commit :
  string -> parent:string option -> files:(string * string) list -> ident:string -> string -> (string, string) result
(** [commit dir ~parent ~files ~ident message]: a commit on [parent] whose tree is the parent's with [files], each
    (path, blob), changed, a blob of {!zero} removing its path. [ident] is the author and committer line after the
    word, as Git writes it: [name <mail> seconds zone]. *)

val ident : string -> float -> string
(** [ident who now]: [who <who@p8.local> seconds +0000], as tools/p8lib writes an agent. *)

val swap : string -> string -> string -> string option -> bool
(** [swap dir ref new old]: [ref] moves to [new] only if it still is [old], none meaning it must not exist yet. *)
