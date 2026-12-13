(** The integrity of the board's objects. The core writes the objects of the board itself (SHA-1 and zlib, with no
    start of Git), so every trunk build asks Git to check every object reachable from the board and the signal, and a
    bad one is named at once instead of when some later read trips on it.

    The tips are read once, before the check starts, and the check walks from those commits and no ref: an agent that
    writes the board while the check runs moves a ref the check never reads, so its new objects cannot be taken for
    missing ones. *)

type finding = { object_ : string;  (** the object Git says is bad, by its name *) said : string  (** Git's line *) }

type verdict =
  | Sound of string list  (** every object reachable from these refs is whole and hashes to its name *)
  | No_board  (** neither the board nor the signal is in this repository, so nothing was checked *)
  | Corrupt of finding list  (** one entry for each bad object, in the order Git named them *)
  | Unchecked of string  (** Git could not check, and why: no object is called sound *)

val refs : string list
(** The refs whose objects are checked: the board and the signal, this clone's and origin's as last fetched. *)

val tips : string -> (string * string) list
(** Pure. [tips listing]: each ref and the object it names, from [git for-each-ref --format='%(objectname) %(refname)']. *)

val findings : string -> finding list
(** Pure. [findings said]: each object Git's check names as bad, once, from what [git fsck] printed. A loose object
    whose content does not hash to its name is named by the name it is stored under, the name every reader asks for,
    never by the hash its content has. *)

val check : string -> verdict
(** [check dir]: the objects reachable from {!refs} in the repository holding [dir], checked by [git fsck] from the
    tips as they stood when the check began. *)

val summary : verdict -> string
(** Pure. The verdict in one line, naming every bad object. *)
