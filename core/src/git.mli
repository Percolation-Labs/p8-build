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

val board_ref : string -> string option
(** [refs/heads/p8-board] if it exists, else [refs/remotes/origin/p8-board], else none. Read only. *)

val board_cards : string -> project:string -> Jx.t list
(** Each card file of one project as it stands at the tip of the board, sorted by path. Empty when there is no board. *)

val event_of_body : string -> event option
(** Pure. A board commit carries its event as one line of JSON at the start of the body. *)

val events : ?branch:string -> string -> project:string -> event list
(** Events for one project on a branch that holds one event per commit, oldest first. The branch is the
    board, [p8-board], unless another is named. Empty when the branch does not exist. *)
