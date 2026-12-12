(** Everything the core knows comes from Git: the trunk's commit messages and the board branch. *)

type commit = { sha : string; author : string; time : float; message : string }

type event = {
  t : float;
  kind : string;
  agent : string option;
  card : string option;
  json : Jx.t;  (** the whole event as recorded *)
}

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

val board_ref : string -> string option
(** [refs/heads/p8-board] if it exists, else [refs/remotes/origin/p8-board], else none. Read only. *)

val board_cards : string -> project:string -> Jx.t list
(** Each card file of one project as it stands at the tip of the board, sorted by path. Empty when there is no board. *)

val event_of_body : string -> event option
(** Pure. A board commit carries its event as one line of JSON at the start of the body. *)

val events : string -> project:string -> event list
(** Board events for one project, oldest first. Empty when there is no board. *)
