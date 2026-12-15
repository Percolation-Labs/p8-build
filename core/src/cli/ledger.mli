(** A card's scratch space and its list of open files, [.git/p8/scratch/<card>.json], as the tool writes them; and
    what a command of the tool last wrote in the shared folder, [.git/p8/written.json]. *)

type entry = { base : string option;  (** what it was opened from *) put : string option  (** what the card last put *) }

val gone : string
val space : Project.t -> string -> string
val read : Project.t -> string -> (string * entry) list
val keep : Project.t -> string -> (string * entry) list -> unit
val hashes : string -> string list -> (string * string option) list
val written : Project.t -> (string * string) list
val copy_in : Project.t -> string -> string -> unit
val clear : ?bases:(string * string option) list -> Project.t -> string -> string list -> unit
(** Out of the scratch space: a copy the trunk holds goes, and so does one still as it was opened from [bases] that
    an earlier commit holds; any other moves to [<card>.dropped] and is named. [TXN-22] *)

val set_aside : string -> string -> string option
(** [set_aside home path]: move the copy to [<card>.dropped], or [.dropped.2] and on when another version is there; where it went. *)

val files_in : string -> string -> string list
(** [files_in home ""]: every file under a scratch space by its path in the project, a link to a folder among them. *)

val release : Project.t -> string -> string list
(** Give up everything a card has open: its copies as {!clear} takes them, its empty folders and its list. The paths it had open. *)

val fresh_dir : string -> string -> string
