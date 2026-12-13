(** Writing to the board, the branch [p8-board]: one event per commit, a card changed only by a compare-and-swap on the
    ref, and the same record on every clone through origin. It writes what tools/p8lib/record and tools/p8lib/sync
    write, so either tool reads what the other wrote.

    A board commit has the subject [<project>: <words>] and, after a blank line, the event as one line of JSON with
    sorted keys: [t], [kind], [project] and the event's own fields. It is written with [git commit-tree] and
    [git update-ref], so no working file, index or checkout takes part, and its author and committer are the event's
    agent, or [p8] when it has none.

    A file that follows the board, [<project>/state.json], is rewritten in the commit of every event by the
    {!follower} a writer is given, as tools/p8lib/record writes it in each of its commits, so every board commit
    carries a current one. A file no follower names is left as the parent commit holds it. *)

type message = {
  kind : string;
  agent : string option;
  card : string option;
  fields : (string * Jx.t) list;  (** the event's own fields, beside [t], [kind], [project], [agent] and [card] *)
  say : string;  (** the subject after [<project>: ], a plain sentence a person can read on a phone *)
}

type file = { path : string; contents : string }
(** A file an event changes: its path on the board, from the top of the repository, and what it holds after. *)

type follower = {
  path : string;  (** the file on the board, from the top of the repository *)
  write : parent:string option -> files:(string * string) list -> event:string -> (string, string) result;
      (** what the file holds after an event: given the commit the event is made on (none for the first), the files
          it changes as path and blob, and the event as its one line of JSON *)
}
(** A file the board keeps in step by itself: rewritten in the commit of every event, from that commit's parent. *)

val card_path : project:string -> string -> string
(** [card_path ~project card] is [<project>/cards/<card>.json], where the board keeps a card. *)

val record :
  ?files:file list -> ?guard:(string option -> bool) -> ?follow:follower list -> string -> project:string -> message ->
  (bool, string) result
(** [record dir ~project m] adds one event to the board of the repository holding [dir], at the time it is written,
    with the files it changes and each file of [follow] as it leaves the board. [guard] is asked about the tip the commit would go
    on, none when there is no board yet, and may refuse. When another writer moves the tip first, it starts again from
    the new tip and asks [guard] again, so a guard always holds over the tip the event lands on. [Ok true] when the
    event was written, [Ok false] when [guard] refused, and an error when Git failed or the board kept moving. *)

val read_card : string -> project:string -> string -> ((string * Jx.t) option, string) result
(** [read_card dir ~project card]: the card as the tip of the board holds it, with the hash of the blob it was read
    from. None when the board has no such card; an error when Git could not read the board or the card is not JSON,
    so an unreadable card is never taken for one that is not there. *)

val write_card :
  ?guard:(string option -> bool) -> ?follow:follower list -> string -> project:string -> card:string -> blob:string option ->
  Jx.t -> message ->
  (bool, string) result
(** [write_card dir ~project ~card ~blob data m]: the card becomes [data], in the commit of the event [m], which names
    the card, only if the card is still the blob [blob] it was read from, none for a card the board does not have
    yet. That compare-and-swap is the claim: of two writers who read the same card, one wins. [guard] is asked as
    {!record} asks it, about the tip the card would land on, so a claim can refuse a tip where another card came to
    hold one of its modules meanwhile (see {!cards_at}): of two cards taking one module at once, one wins. [Ok false]
    when the card had changed or [guard] refused. *)

val cards_at : string -> project:string -> string option -> (Jx.t list, string) result
(** [cards_at dir ~project tip]: the cards of the project as the board commit [tip] holds them, sorted by path; none
    for no tip. What a [guard] reads to ask who holds what at the tip it is asked about. An error when Git could not
    list the tip or a card is not JSON, so a guard never reads an unreadable board as one nobody holds. *)

type flash = {
  agent : string;  (** the agent, as its file [<project>/<agent>.json] names it *)
  card : string;
  t : float;  (** when it was flashed, in seconds *)
  step : int;
  of_ : int;  (** the [of] of [p8 progress]: how many steps there are *)
  note : string;
}
(** One flash, as [p8 progress] writes it on the signal branch [p8-now]. *)

val latest_flashes : string -> project:string -> (flash list, string) result
(** The latest flash of each agent of the project, newer of this clone's and origin's as the last {!sync} brought it
    in, sorted by agent; of two with the same time, origin's. A flash that lacks one of the fields above is not read.
    An error when Git could not read a signal branch. Read only: the flashes a lease is measured by. *)

val flashes : string -> project:string -> (Jx.t list, string) result
(** {!latest_flashes}, each as the JSON object Python wrote, with [agent], [card], [note], [of], [step] and [t]: the
    shape {!Lease.seen} takes until it takes {!flash}. An error when Git could not read a signal branch, so an
    unreadable [p8-now] never makes a live holder look silent. *)

val sync : string -> (string list, string) result
(** Bring the board in step with origin: fetch origin's board and its signal branch, take origin's board when this
    clone has nothing of its own, replay on top of it each event only this clone has, and push. An event is dropped
    when a file it changes is no longer what it started from on origin; [Ok] lists the subjects of those dropped.
    With no origin, or with [P8_OFFLINE] set, it does nothing and gives [Ok []]. An error when origin cannot be
    reached or kept moving, so the caller says it works on the local board. *)
