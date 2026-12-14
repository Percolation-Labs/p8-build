(** Everything the core knows comes from Git: the trunk's commit messages and the board branch. *)

type commit = { sha : string; author : string; time : float; message : string }

(** What a message on the board is: the kinds the tool records (the [SAY] table and the events of
    [tools/p8lib]), the founding's [accepted] and the core's own receipt, [seen]. A kind this list does not name is
    kept as [Other] with its word, never lost. *)
type kind =
  | Claim | Done | Commit | Need | Take | Occupied | Test | Check | Unowned_dirty | Open | Setting | Pr | Break_found
  | Follow | Decision | Note | Steer | Progress | Parked | Handed_back | Taken_back | Extend | Rebox | Verified | Retro
  | Put | Put_refused | In_place | Accepted | Seen
  | Other of string  (** a kind the core does not know, with the word it was recorded under *)

val kind_of_string : string -> kind
(** Pure. The kind a recorded word names: [kind_of_string "put_refused"] is [Put_refused], an unknown word is [Other]. *)

val kind_name : kind -> string
(** Pure. The word a kind is recorded under, so [kind_of_string (kind_name k) = k] for every [k]. *)

val kinds : kind list
(** Pure. Every kind the core knows by name, which is every kind but [Other]. *)

type event = {
  t : float;  (** when it was recorded, in seconds since the epoch *)
  kind : kind;
  agent : string option;
  card : string option;
  json : Jx.t;  (** the whole event as recorded *)
}

val parse_event : string -> (event, string) result
(** Pure. A board commit carries its event as one line of JSON, the last line of its message that begins an object,
    whatever words stand above it. The whole message may be given, or its body. An error says why there is no event in
    it: no line begins a JSON object, or the object has no [kind] or no [t]. *)

(** Every read below that can fail returns a result: an error says which git command failed in which folder and what
    Git said, so a history Git could not read never looks like an empty one. *)

val git : string -> string list -> (Proc.output, Proc.failure) result
(** Run git in a folder. What Git printed is in the [Ok]; a Git that failed is the [Error], carrying its own words in
    {!Proc.failure.printed} for the few reads that mean to quote a Git that failed. *)

val read : string -> string list -> (string, string) result
(** Run git in a folder and give what it printed; a Git that did not end well is an error that names what was
    attempted, how it ended and what Git said. *)

val lookup_ref : string -> string -> (string option, string) result
(** [lookup_ref dir "p8-good"] is [refs/heads/p8-good] if it exists, else [refs/remotes/origin/p8-good], else none;
    an error when Git cannot say whether either exists. *)

val file_at : string -> rev:string -> path:string -> string option
(** The contents of one file as a revision holds it, by its path relative to the folder asked in. None when the
    revision or the path is not there. No stage builds a git command of its own for this. *)

val resolve : string -> string -> (string option, string) result
(** The full hash of the commit a revision names. None when nothing has that name; an error when the name is there and
    its commit cannot be read, or when Git cannot say. A full hash is always a name, so one whose commit is not in the
    repository is an error. *)

val tip : string -> string -> (string option, string) result
(** [tip dir "p8-good"]: the commit the branch {!lookup_ref} finds stands at. None when there is no such branch; an
    error when Git cannot read it. *)

val is_ancestor : string -> of_:string -> string -> (bool, string) result
(** [is_ancestor dir ~of_:"HEAD" rev]: whether [rev] is an ancestor of [of_], or the same commit. An error when Git
    cannot read the history between them. *)

val toplevel : string -> (string, string) result
(** The top folder of the repository holding the given folder. *)

val git_dir : string -> (string, string) result
(** The absolute git dir of the repository holding the given folder. *)

type place = { top : string; git_dir : string }
(** Where the repository holding a folder is: its top folder and its absolute Git folder. *)

val place : string -> (place, string) result
(** Both of {!toplevel} and {!git_dir} from one start of Git. *)

val head : string -> (string option, string) result
(** Short hash of HEAD. None in a repository with no commit yet; an error when Git cannot read HEAD. *)

val parse_log : string -> (commit list, string) result
(** Pure. Reads the output of [git log --format=%H%x1f%an%x1f%at%x1f%B%x1e]. An error names the record that is
    not a hash, author, time and message, or whose time is not a number, never a commit at time 0. *)

val log : string -> string -> (commit list, string) result
(** [log dir rev]: the commits reachable from [rev], oldest first. An error when Git cannot read them. *)

val trunk : string -> (commit list, string) result
(** Commits reachable from HEAD, oldest first. Empty in a repository with no commit yet; an error when HEAD names a
    history Git cannot read. *)

val clauses : string -> (Clause.state, string) result
(** The clauses the trunk's commit messages introduce and retire, as {!Clause.of_commits} reads them from {!trunk}. *)

val roots_of_listing : string -> string list
(** Pure. Reads a listing of paths, one to a line, and gives the folder of every project in it: each path that ends
    in [.p8/schematic.json] names one, by the folder that holds its [.p8]. Relative to the top of the listing, [""]
    for the root project, sorted, each once. *)

val project_roots : string -> (string list, string) result
(** The projects a repository tracks, as {!roots_of_listing} reads them from the tracked files under the given
    folder. A schematic that is not tracked names no project. An error when Git cannot list the tracked files. *)

val parse_touched : string -> (string * string list) list
(** Pure. Reads the output of [git log --name-only --format=%x1e%H]: each commit's full hash with the files it
    touched, in the order of the log. A commit that touched nothing has an empty list. *)

val touched : string -> ((string * string list) list, string) result
(** The files each commit reachable from HEAD touched, newest first, paths relative to the top of the repository.
    Empty with no commit yet; an error when Git cannot read the history. *)

val parse_batch : string -> string option list
(** Pure. Reads the output of [git cat-file --batch]: one entry for each name the batch was asked about, in the
    order asked, the contents of the object or none for a name it could not read. *)

val read_board_cards : string -> project:string -> (Jx.t list, string) result
(** Each card file of one project as it stands at the tip of the board, sorted by path. Empty when there is no
    board. Every card is read in one Git process, so a board of four hundred cards costs what one card costs. An
    error when Git cannot read the board, or names the card file that is not JSON. *)

val read_events : ?branch:string -> string -> project:string -> (event list, string) result
(** Events for one project on a branch that holds one event per commit, oldest first. The branch is the
    board, [p8-board], unless another is named. Empty when the branch does not exist; an error when Git cannot say
    whether it does, or cannot read its history. A commit whose body is not an event is not one of them. *)

val events_at : string -> project:string -> string -> (event list, string) result
(** [events_at dir ~project tip]: the events of the commit [tip] and all before it, oldest first, as {!read_events}
    reads a branch; for a caller that already read the tip, so no Git is started to look the branch up. An error
    when Git cannot read the history. *)

val events_since : string -> project:string -> since:string -> string -> (event list, string) result
(** [events_since dir ~project ~since rev]: the events [rev] has and [since] has not, oldest first. An error when Git
    cannot read the range, so that a caller who waits for messages never takes that for silence. *)

val strays_since : string -> since:string -> string -> ((commit * string) list, string) result
(** [strays_since dir ~since rev]: the commits of the same range that hold no event, each with why, which
    {!events_since} leaves out, so that a listener can say what it could not hand over. *)
