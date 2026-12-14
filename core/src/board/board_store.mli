(** The objects and refs of one repository for as long as one process runs, with as few starts of Git as can be: one
    [git rev-parse] says where the repository keeps its objects, its push hook and its config, one long-lived
    [git cat-file --batch] answers every object and ref asked about, and an object is written here as a loose file,
    with no Git at all. Nothing read is kept: the reader looks a ref up again each time, so what another agent wrote
    a moment ago is seen. A process made by [fork] starts its own reader and never shares its parent's. *)

type where = {
  objects : string;  (** the folder Git keeps its objects in *)
  hook : string;  (** where Git looks for the push hook, [core.hooksPath] followed *)
  config : string;  (** the repository's own config file, which a worktree shares *)
  common : string;  (** the Git folder the refs live in, which a worktree shares *)
}
(** Where the repository holding a folder keeps what the board reads and writes, each an absolute path. *)

val where : string -> (where, string) result
(** [where dir]: asked of Git once for each folder in a process and kept for the rest of it. An error when [dir] is in
    no repository. *)

type obj = { hash : string; kind : Board_loose.kind; data : string }
(** An object as the reader gives it: its hash, its kind and its content byte for byte. *)

val read : string -> string -> (obj option, string) result
(** [read dir name]: the object a name stands for (a hash, a ref, or [<commit>:<path>]), none when nothing has that
    name. An error when the reader could not be started or gave an answer that is not one, since what follows it
    could be read as the answer to the next question. *)

val named_ref : string -> string -> (bool, string) result
(** [named_ref dir ref]: whether the ref is written in the repository's files (a loose ref or a line of
    [packed-refs]), whatever it names. Reads files only, and starts no Git at the top of a clone that is no worktree. What tells a ref that names an object Git cannot read from
    no ref at all. *)

val write : string -> Board_loose.kind -> string -> (string, string) result
(** [write dir kind content]: the hash of the object, written as a loose file into the object store unless it is
    there already, whole beside its place and then renamed, so no reader sees half of it. *)
