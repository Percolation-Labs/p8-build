(** The board's talk with origin, as tools/p8lib/sync and gitio talk to it (SYNC-2): one fetch brings in the board and
    the signal for the whole process, and is made again only when told origin moved; every fetch and push runs with
    [maintenance.auto=false], [gc.auto=0] and [push.negotiate=false] on that call only; a push of the board leaves out
    the pre-push hook only when the hook is exactly p8's guard, which refuses nothing but a push to the trunk. A lost
    lock on a remote-tracking ref, which another sync in the same clone holds for an instant, is tried again a bounded
    number of times and is never taken for an origin that could not be reached. *)

val has_origin : string -> bool
(** Whether the repository has a remote named origin and [P8_OFFLINE] is not set to anything. Read from the
    repository's config file where it gives origin a plain url and rewrites no address; Git is asked otherwise. *)

val origin_in : string -> bool
(** Pure. Whether the text of a config file gives the remote origin a url, where Git would use it as written: false
    when it rewrites addresses ([insteadOf]), since only Git then knows. *)

val guard_hook : entry:string -> string
(** Pure. The pre-push hook [p8 init] installs for the tool whose script is [entry], byte for byte. *)

val is_lock_lost : string -> bool
(** Pure. Whether what Git said on failing is that another process held the lock on a ref this instant. *)

type freshness = Once  (** origin as this process last fetched it, fetched now if it has not been *) | Again  (** fetched anew *)

type fetched = Fetched | Unreached of string  (** what origin or Git said *) | Locked_out of string  (** the lock stayed lost *)

val fetch : string -> freshness -> fetched
(** [fetch dir how]: origin's board and signal brought into {!Board_git.remote} and {!Board_git.signal_remote} in one
    fetch, each as a pattern that matches its one branch, so a branch origin lacks is no error and one it dropped is
    pruned. With [Once], a process fetches a repository once. A fetch that lost the lock on a remote-tracking ref to
    another sync of the same clone is tried again, up to ten times over about two seconds, and then is [Locked_out]. *)

val seen : string -> unit
(** [seen dir]: origin was fetched for this command already, by the tool that asks, so a [Once] fetch is not made again. *)

type pushed = Pushed | Moved  (** origin's board moved since the fetch *)

val push_board : ?tool:string -> string -> string -> (pushed, string) result
(** [push_board ?tool dir mine]: push the local board to origin; once pushed, {!Board_git.remote} is [mine]. [tool]
    is the p8.py of the tool that asked: where the pre-push hook is its guard, byte for byte, the push leaves it out,
    since the guard refuses nothing on [refs/heads/p8-*]. Any other hook runs. *)
