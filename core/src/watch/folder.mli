(** The shared folder as the fault lines read it: what changed there that no command of the tool wrote, and which folders
    are projects of their own. Both answers take a read of the whole folder: git status, the content of every changed
    file and a list of every file. So a read is kept in this clone, in [.git/p8/ground.json], with the trunk commit and
    the index it was read at, and never on the board, because it is what one folder on one machine holds. *)

type t = {
  edited : (string * string option) list;
      (** every changed file of the project that no command wrote, with the name Git gives its content, none for one
          that is gone, in the order Git names them *)
  nested : string list;  (** the folder of every project nested in this one *)
}

val changed : prefix:string -> string -> string list
(** Pure. The files of [git status --porcelain -z] that lie under [prefix], without it, each once. A move is two
    files: the old path, then the new one. *)

val within : string -> string -> bool
(** Pure. [within path folder]: whether the path lies in the folder. *)

val read : Project.t -> fresh:bool -> (t, string) result
(** The folder read now when [fresh] is asked for or nothing kept here was read at the trunk commit and index that
    stand now, and otherwise the read kept from before. *)

val put_by : Project.t -> card:string -> (string * string option) -> bool
(** Whether a file holds what this card last put there, as the list of its open files says. *)
