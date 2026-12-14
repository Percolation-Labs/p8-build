(** The version of this p8b: the one in the file VERSION that a release and this repository both keep beside the
    tool. It is read from the disk alone, so it is known with no project, no repository and no network. *)

val beside : string -> string option
(** [beside program]: the version of the tool [program] belongs to, links followed. The tool is the nearest folder
    above it that holds [tools/p8.py]. None when there is no such folder, or it holds no VERSION. *)

val line : string -> string
(** What [p8b --version] prints for the program at this path, worded as [p8 --version] words it. *)
