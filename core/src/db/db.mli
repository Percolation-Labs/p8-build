(** The registered stage summary reports a count, never a local output path: summaries are published on the site. *)

(** The local database of learned facts. In v0 it is one file of JSON lines, rebuilt whole from Git history
    on every build. Nothing is ever edited in place. *)

val facts : ?builds:Git.event list -> trunk:Git.commit list -> events:Git.event list -> unit -> Jx.t list
(** Pure. One [agent] fact per commit author on the trunk, one [card] fact per card seen on the board,
    one [test_run] fact per recorded test run, one [check_run] fact per recorded schematic check, and one
    [trunk_build] fact per recorded build of the trunk, with the merges it covered and whether it broke.
    The card facts are read in one pass over the events, in the order the cards first appear, so they cost
    the events and not cards times events. *)

val trunk_path : git_dir:string -> project:string -> string
(** [<git dir>/p8/facts/<project>.trunk.json], what the trunk stage found in the latest build here. *)

val path : git_dir:string -> project:string -> string
(** [<git dir>/p8/facts/<project>.jsonl] *)

val faults_path : git_dir:string -> project:string -> string
(** [<git dir>/p8/facts/<project>.faults.json], the latest answer of the faults stage. *)

val write : string -> Jx.t list -> unit
