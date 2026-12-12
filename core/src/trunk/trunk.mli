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
  | Unreadable of string  (** bisect named a commit this Git cannot read, so there is no subject and no trailers *)
  | Undecided of string list
      (** the commits the gate could not run at, any of which could still hold the break, so no culprit is named *)
  | Lost of string  (** bisect ran and named no commit *)

type result = { head : string; good : string option; covered : int option; broke : bool; trace : trace }
(** [covered] is the number of commits since [p8-good]: the merges this build covers. *)

val trailers : string -> string option * string option
(** Pure. The [Card:] and [Agent:] trailers of a commit message. *)

val first_bad : string -> string option
(** Pure. The hash in the line of bisect's report that ends [is the first bad commit], wherever that line was
    found. It is also how the trace asks whether bisect decided at all. *)

val bad_commit : string -> Proc.result -> string option
(** The first bad commit after a bisect in the worktree at the given folder. It is read from the ref Git leaves,
    [refs/bisect/bad], so the answer does not depend on which stream the version of Git chose for its report: 2.43
    on Linux writes it to standard output, 2.56.1 on macOS to standard error. Both streams of the given result are
    then read with {!first_bad}, for a Git that leaves no such ref. Asked only once the report says a first bad
    commit was found: until then the ref points at the earliest commit known to be bad, which is the head. *)

val culprit : string -> string -> culprit option
(** The commit a bisect named, with the subject and the trailers of its message. None when Git in the given folder
    cannot read that commit: a message it did not hand back carries no subject and no trailers, and an empty one
    would name a commit and read as a break nobody owns. *)

val summary : result -> string
val to_json : project:string -> t:float -> result -> Jx.t
(** The build as one event, in the shape of a board event with kind [build]. *)

val find : Project.t -> broke:bool -> ready:(unit -> string option) -> gate:(string -> string list) -> result
(** Look at the trunk. [gate dir] is the command that runs the gating stages on the project in a checkout at [dir]
    and exits 0 when they pass, 125 when they cannot run there at all. [ready ()] says why the gate can run at no
    commit whatever, and is asked before any worktree is made. Both are used only when [broke] is true. *)

val mark : Project.t -> Jx.t -> (string, string) Stdlib.result
(** Record a build in Git: add its event as one commit on the branch [p8-builds], and move [p8-good] to the
    built commit when the build did not break. Refuses an event whose commit is not the head. Pushes nothing. *)
