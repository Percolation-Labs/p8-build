(** A tree of the board as values, and the edit that changes files in it. Pure: no processes and no Git. Reading
    and writing trees is {!Board_git}; walking down the folders a change reaches is {!Board_obj}. *)

type mode =
  | Regular  (** Git's mode 100644, the only mode the board writes *)
  | Executable  (** 100755 *)
  | Symlink  (** 120000 *)

type kind = Blob of mode | Tree  (** a folder, Git's mode 040000 *)

type entry = { name : string; kind : kind; hash : string }
(** One entry of a tree. [name] has no slash when it is read from one folder, and is a whole path from the top when it
    is read with every folder opened. *)

type change =
  | Put of string  (** the path holds this blob, added or replaced *)
  | Remove  (** the path holds nothing, whatever it held *)

type edit = { path : string; change : change }
(** One change to one file, the path from the folder the edit is made to. *)

type folder = { name : string; was : string option; edits : edit list }
(** A folder under this one that a change reaches: the tree it was, none when it was no folder, and the changes inside
    it, by paths from it, in the order given. *)

type level = { entries : entry list; folders : folder list }
(** One folder after its own files are changed, before the folders under it are written: [entries] are the entries
    it keeps or gains, sorted by name, without any of [folders]; each of [folders] becomes one tree entry once written. *)

val level : entry list -> edit list -> level
(** [level held edits]: the folder that held [held] with these edits made. A file named directly is put or removed,
    and wins over changes below the same name; any other name becomes a {!folder}, with [was] the tree [held] had
    there, if it had one. A name no edit reaches is kept as it was. *)

val mode_of : string -> (kind, string) result
(** A kind from Git's octal mode as [ls-tree] writes it. An error names a mode the board never holds, a submodule. *)

val mode_to : kind -> string
(** Git's octal mode of a kind, as [mktree] reads it. *)
