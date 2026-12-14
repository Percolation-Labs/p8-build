(** The one build of the trunk (ADR 0005). A build covers every merge since the last trunk that built
    clean, which the branch [p8-good] points at. When a gate fails, Git bisect finds the first bad commit
    between [p8-good] and the head, in a spare worktree, by running the gating stages at each step.

    The trace names a commit, a card and an agent only where it proved them. A commit the gate cannot run at
    answers 125 and is left out of the search, and a search a skip leaves undecided names nobody. *)

type culprit = { commit : string; subject : string; card : string option; agent : string option }

type trace =
  | Clean  (** the gates passed, nothing to trace *)
  | No_good  (** there is no [p8-good] branch yet *)
  | Off_trunk  (** [p8-good] is not an ancestor of the head *)
  | Uncommitted  (** the gates pass on a clean checkout of the head, so the break is in files not committed *)
  | Cannot_gate of string  (** the gate cannot run here at all, so no commit can be gated and none is named *)
  | Good_already_red of string  (** the gate does not pass at the commit marked good, so nothing after it can be judged *)
  | Found of culprit
  | Unreadable of { commit : string; why : string }
      (** bisect named a commit this Git cannot read, and what Git said, so there is no subject and no trailers *)
  | Undecided of string list
      (** the commits the gate could not run at, any of which could still hold the break, so no culprit is named *)
  | Lost of string  (** bisect ran and named no commit *)

type result = { head : string; good : string option; covered : int option; broke : bool; trace : trace }
(** [covered] is the number of commits since [p8-good]: the merges this build covers. *)

val trailers : string -> string option * string option
(** Pure. The [Card:] and [Agent:] trailers of a commit message. *)

val bad_commit : string -> (Proc.output, Proc.failure) Stdlib.result -> (string option, string) Stdlib.result
(** The first bad commit after [git bisect run] ended with the given answer in the worktree at the given folder.
    Only a bisect that ended well decided, and then the ref Git leaves, [refs/bisect/bad], says which commit.
    The report is prose that changes between versions of Git, so it is not read. None when the search did not decide;
    an error when Git cannot read that ref. *)

val culprit : string -> string -> (culprit, string) Stdlib.result
(** The commit a bisect named, with the subject and the trailers of its message. An error when Git in the given folder
    cannot read that commit: a message it did not hand back carries no subject and no trailers, and an empty one
    would name a commit and read as a break nobody owns. *)

val summary : result -> string
val to_json : project:string -> t:float -> result -> Jx.t
(** The build as one event, in the shape of a board event with kind [build]. *)

val find : Project.t -> broke:bool -> ready:(unit -> string option) -> gate:(string -> string list) -> (result, string) Stdlib.result
(** Look at the trunk. [gate dir] is the command that runs the gating stages on the project in a checkout at [dir]
    and exits 0 when they pass, 125 when they cannot run there at all. [ready ()] says why the gate can run at no
    commit whatever, and is asked before any worktree is made. Both are used only when [broke] is true.
    A branch that does not exist is a trace, such as [No_good]. An error when Git cannot read the head, the branch or
    the history between them, with what Git said: the stage then fails and keeps no record of the build. *)

val good_ref : Project.t -> string
(** The branch that holds a project's last clean trunk: [p8-good] for the project at the top of its repository,
    [p8-good-<name>] for a project in a folder of it, so two projects in one repository never move each other's. *)

val mark : Project.t -> Jx.t -> (string, string) Stdlib.result
(** Record a build in Git: add its event as one commit on the branch [p8-builds], and move [p8-good] to the
    built commit when the build did not break. Refuses an event whose commit is not the head. Pushes nothing.
    An error, with nothing written, when Git cannot read the head or [p8-builds]. *)

val path : git_dir:string -> project:string -> string
(** [<git dir>/p8/facts/<project>.trunk.json], what the trunk stage found in the latest build here. *)
