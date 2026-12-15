(** Git owns the repository storage. A long-lived [git cat-file --batch] reads objects, [git hash-object] writes
    them, and [git show-ref] checks refs. Nothing read is cached, so another agent's writes are seen. A forked child
    starts its own reader. Repository paths are asked of Git once per folder and process. *)

type where = {
  hook : string;  (** where Git looks for the push hook, [core.hooksPath] followed *)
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
(** [named_ref dir ref]: whether Git resolves this exact ref. A missing ref is false; a broken ref or a failed
    lookup is an error. No assumption is made about the repository's ref storage format. *)

val write : string -> Board_loose.kind -> string -> (string, string) result
(** [write dir kind content]: ask Git to hash and write the object's exact content, returning its object ID.
    Invalid objects and storage failures are errors. No ref, index or working file is changed. *)
