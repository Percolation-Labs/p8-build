(** Git object kinds at the process boundary, and the legacy raw SHA-1 used for stable need identifiers.
    Object hashing, storage and tree encoding are delegated to Git. *)

type kind = Blob | Tree | Commit | Tag  (** the four kinds of object Git keeps *)

val kind_of_string : string -> (kind, string) result
(** Pure. The kind Git names in a header or in [cat-file --batch]'s answer, or an error naming the word. *)

val kind_to_string : kind -> string
(** Pure. The word Git names a kind by. *)

val sha1 : string -> string
(** Pure. The SHA-1 of the bytes, as forty lower-case hex digits. *)
