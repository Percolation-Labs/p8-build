(** The local database of learned facts. In v0 it is one file of JSON lines, rebuilt whole from Git history
    on every build. Nothing is ever edited in place. *)

val facts : trunk:Git.commit list -> events:Git.event list -> Jx.t list
(** Pure. One [agent] fact per commit author on the trunk, one [card] fact per card seen on the board,
    one [test_run] fact per recorded test run, one [check_run] fact per recorded schematic check. *)

val path : git_dir:string -> project:string -> string
(** [<git dir>/p8/facts/<project>.jsonl] *)

val faults_path : git_dir:string -> project:string -> string
(** [<git dir>/p8/facts/<project>.faults.json], the latest answer of the faults stage. *)

val write : string -> Jx.t list -> unit
