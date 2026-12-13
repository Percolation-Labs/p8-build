(** The bytes of a Git object, made and read here so the board writes and reads objects with no start of Git: the
    name Git gives an object (SHA-1 of its header and content), the loose file Git stores it in (zlib), and a tree in
    the binary form a tree object holds. All pure. *)

type kind = Blob | Tree | Commit | Tag  (** the four kinds of object Git keeps *)

val kind_of_string : string -> (kind, string) result
(** Pure. The kind Git names in a header or in [cat-file --batch]'s answer, or an error naming the word. *)

val kind_to_string : kind -> string
(** Pure. The word Git names a kind by. *)

val sha1 : string -> string
(** Pure. The SHA-1 of the bytes, as forty lower-case hex digits. *)

val name : kind -> string -> string
(** Pure. [name kind content]: the hash Git names the object by, the SHA-1 of [<kind> <length>\000<content>]. *)

val loose : kind -> string -> string
(** Pure. [loose kind content]: the bytes of the loose file Git keeps the object in: its header and content as a zlib
    stream of stored blocks, which every reader of zlib inflates. *)

val tree_bytes : Board_tree.entry list -> string
(** Pure. The content of a tree object holding exactly these entries, in Git's order, where a folder sorts as if its
    name ended in a slash. *)

val tree_entries : string -> (Board_tree.entry list, string) result
(** Pure. The entries of a tree object's content, in the order it holds them, or an error saying where it is not a
    tree. *)
