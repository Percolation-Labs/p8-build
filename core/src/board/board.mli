(** Writing to the board, the branch [p8-board]: one event per commit, a card changed only by a compare-and-swap on the
    ref, and the same record on every clone through origin. It writes what tools/p8lib/record and tools/p8lib/sync
    write, so either tool reads what the other wrote.

    A board commit has the subject [<project>: <words>] and, after a blank line, the event as one line of JSON with
    sorted keys, as the global type Event writes it through {!Board_json.line}. It is written with [git commit-tree]
    and [git update-ref], so no working file, index or checkout takes part. A card is the global type Card, written
    through {!Board_json.pretty}.

    A file that follows the board, [<project>/state.json], is rewritten in the commit of every event by the
    {!follower} a writer is given, as tools/p8lib/record writes it in each of its commits, so every board commit
    carries a current one. A file no follower names is left as the parent commit holds it. *)

type message = {
  author : string;  (** who writes the event: the author and committer of its commit, the event's agent where it has one *)
  body : Event_types.event_body;  (** the event, of the global type Event; {!record} stamps its [t] and [project] *)
  say : string;  (** the subject after [<project>: ], a plain sentence a person can read on a phone *)
}
(** One event to write. Its shape is the global type Event (core/types/event.types), so nothing writes an event by
    hand and the bytes are the ones the Python tool writes for the same event. *)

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

val given :
  string -> edits:Board_tree.edit list -> unchanged:(string * string option) list -> follow:follower list -> ident:string ->
  event:string -> string -> (bool, string) result
(** [given dir ~edits ~unchanged ~follow ~ident ~event message]: one board commit whose message, [event] its last line,
    a tool made whole, with the files it changes and each file of [follow], over a tip where each path of [unchanged]
    is still that blob (none: no such file). A lost race starts again from the new tip, as {!record} does. [Ok false]
    when a file of [unchanged] changed. The one writer of the commits of tools/p8lib/record. *)

val text : project:string -> now:float -> message -> string
(** Pure. The message of the board commit that carries [m] written at [now]: [<project>: <say>], a blank line, and the
    event as one line, its [t] rounded to the millisecond as tools/p8lib/record stamps it. What {!record} commits, and
    what a writer that makes its own commit, such as the receipt of {!Watch}, commits. *)

val read_card : string -> project:string -> string -> ((string * Card_types.card) option, string) result
(** [read_card dir ~project card]: the card as the tip of the board holds it, read into the global type Card, with the
    hash of the blob it was read from. None when the board has no such card; an error when Git could not read the board
    or the card is not a Card, naming what is wrong, so an unreadable card is never taken for one that is not there. *)

type lease =
  | Taken of file  (** a lease file written: the thing it names is held by the card it names *)
  | Freed of string  (** a lease file removed, by its path: the thing is held by nobody *)
(** One lease file a card write changes. Each leased file or contract has one file on the board, so when two clones grant
    the same thing at once both change that one file, and the sync of the second drops its whole event: of two grants
    only one wins, across clones as on one. *)

val write_card :
  ?guard:(string option -> bool) -> ?follow:follower list -> ?leases:lease list -> string -> project:string ->
  blob:string option -> Card_types.card -> message ->
  (bool, string) result
(** [write_card dir ~project ~blob card m]: the card [card.id] becomes [card], in the commit of the event [m], only if
    the card is still the blob [blob] it was read from, none for a card the board does not have yet. That
    compare-and-swap is the claim: of two writers who read the same card, one wins. [guard] is asked as {!record} asks
    it, about the tip the card would land on, so a claim can refuse a tip where another card came to hold one of its
    modules meanwhile (see {!cards_at}): of two cards taking one module at once, one wins. [Ok false] when the card had
    changed or [guard] refused. [leases] go in the same commit as the card. *)

val cards_at : string -> project:string -> string option -> (Card_types.card list, string) result
(** [cards_at dir ~project tip]: the cards of the project as the board commit [tip] holds them, read into the global
    type Card, sorted by path; none for no tip. What a [guard] reads to ask who holds what at the tip it is asked
    about. An error when Git could not list the tip or a card is not a Card, naming the card by its id and saying what
    is wrong, so a guard never reads an unreadable board as one nobody holds, nor a malformed card as one holding
    nothing. *)

val cards : string -> project:string -> (Card_types.card list, string) result
(** [cards dir ~project]: the cards of the project at the tip of the board, as {!cards_at} reads them; none when there
    is no board yet. Read through the one reader, so a board of four hundred cards starts no Git of its own. *)

val latest_flashes : string -> project:string -> (Flash_types.flash list, string) result
(** The latest flash of each agent of the project, read into the global type Flash, newer of this clone's and
    origin's as the last {!sync} brought it in, sorted by agent; of two with the same time, origin's. An error when Git could not read a signal branch or a flash is not a
    Flash, naming the file and the field, so an unreadable [p8-now] never makes a live holder look silent. Read only:
    the flashes a lease is measured by. *)

val sync : ?tool:string -> string -> (string list, string) result
(** Bring the board in step with origin: fetch origin's board and its signal branch, once for the whole process
    unless a push finds origin moved, take origin's board when this
    clone has nothing of its own, replay on top of it each event only this clone has, and push, once every object of
    the board can be read, and tally the rounds it took in the clone's [p8/board-rounds]. A push origin refuses because
    it moved first is tried again after a wait that grows at random, for up to 30 seconds. An event is dropped
    when a file it changes is no longer what it started from on origin; [Ok] lists the subjects of those dropped.
    With no origin, or with [P8_OFFLINE] set, it does nothing and gives [Ok []]. [tool] is the p8.py of the tool
    that asked, whose guard a push of the board may leave out ({!Board_reach.push_board}). An error when origin
    cannot be reached, when another sync of this clone kept the lock on origin's board past its retries, or when
    origin kept moving, each saying which, so the caller says plainly that it works on the local board. *)
