(** Everything the core knows comes from Git: the trunk's commit messages and the board branch. *)

type commit = { sha : string; author : string; time : float; message : string }

type event = {
  t : float;
  kind : string;
  agent : string option;
  card : string option;
  json : Jx.t;  (** the whole event as recorded *)
}

val git : string -> string list -> Proc.result
(** Run git in a folder. *)

val find_ref : string -> string -> string option
(** [find_ref dir "p8-good"] is [refs/heads/p8-good] if it exists, else [refs/remotes/origin/p8-good], else none. *)

val file_at : string -> rev:string -> path:string -> string option
(** The contents of one file as a revision holds it, by its path relative to the folder asked in. None when the
    revision or the path is not there. No stage builds a git command of its own for this. *)

val resolve : string -> string -> string option
(** The full hash a revision names. *)

val toplevel : string -> (string, string) result
val git_dir : string -> (string, string) result
(** The absolute git dir of the repository holding the given folder. *)

val head : string -> string option
(** Short hash of HEAD. *)

val parse_log : string -> commit list
(** Pure. Reads the output of [git log --format=%H%x1f%an%x1f%at%x1f%B%x1e]. *)

val trunk : string -> commit list
(** Commits reachable from HEAD, oldest first. *)

val clauses : string -> Clause.state

val roots_of_listing : string -> string list
(** Pure. Reads a listing of paths, one to a line, and gives the folder of every project in it: each path that ends
    in [.p8/schematic.json] names one, by the folder that holds its [.p8]. Relative to the top of the listing, [""]
    for the root project, sorted, each once. *)

val project_roots : string -> string list
(** The projects a repository tracks, as {!roots_of_listing} reads them from the tracked files under the given
    folder. A schematic that is not tracked names no project. *)

val parse_touched : string -> (string * string list) list
(** Pure. Reads the output of [git log --name-only --format=%x1e%H]: each commit's full hash with the files it
    touched, in the order of the log. A commit that touched nothing has an empty list. *)

val touched : string -> (string * string list) list
(** The files each commit reachable from HEAD touched, newest first, paths relative to the top of the repository. *)

val board_ref : string -> string option
(** [refs/heads/p8-board] if it exists, else [refs/remotes/origin/p8-board], else none. Read only. *)

val parse_batch : string -> string option list
(** Pure. Reads the output of [git cat-file --batch]: one entry for each name the batch was asked about, in the
    order asked, the contents of the object or none for a name it could not read. *)

val board_cards : string -> project:string -> Jx.t list
(** Each card file of one project as it stands at the tip of the board, sorted by path. Empty when there is no
    board. Every card is read in one Git process, so a board of four hundred cards costs what one card costs. *)

val event_of_body : string -> event option
(** Pure. A board commit carries its event as one line of JSON at the start of the body. *)

val events : ?branch:string -> string -> project:string -> event list
(** Events for one project on a branch that holds one event per commit, oldest first. The branch is the
    board, [p8-board], unless another is named. Empty when the branch does not exist. *)

val events_since : string -> project:string -> since:string -> string -> (event list, string) result
(** [events_since dir ~project ~since rev]: the events [rev] has and [since] has not, oldest first. An error when Git
    cannot read the range, so that a caller who waits for messages never takes that for silence. *)
