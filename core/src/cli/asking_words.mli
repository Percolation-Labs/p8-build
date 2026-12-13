(** The pure half of {!Asking}: what an ask wants, what the board says back in words, and how each card stands once a
    verdict of {!Lease.ask} is written. No processes and no Git. *)

type want =
  | Claim  (** take the card, and with it the contract of each module it was cut with *)
  | Extend of { module_ : string; why : string }  (** grow the card's surface, where it may work, by one module; no lease is asked *)
  | Lease of Lease.thing list  (** p8 open, or a put that changes a contract: a lease on each of these things *)
  | Release of { files : string list; why : string }  (** a commit or a drop gives the leases on these files back *)

type ask = {
  card : string;
  agent : string;
  want : want;
  worked : (string * float) list;
      (** by card, when its scratch space last changed on this machine, as the Python tool measures it; empty when
          p8b is run alone, which then hears a holder by its events and flashes only, as another machine does *)
  state_by : string list;
      (** the command of the tool that writes the board's state.json, word for word (its interpreter, then its p8.py),
          run as [<command> state-file] for every board commit this ask makes so each carries a current one; empty when
          p8b is run alone, which leaves state.json as its parent holds it *)
}

val things : ask -> Card_types.card -> Lease.thing list
(** What the lease is asked for: a claim, the contracts of the card; an open, its things; nothing for the rest. *)

val thing_words : Lease.thing -> string
(** [the file <path>] or [the contract of the module <m>]. *)

val refusal : Lease.seen -> now:float -> Lease.hold * float option -> string
(** What a refused ask is told about one thing: who holds it on which card, when that holder was last heard from
    there, the step it declared if that step has not passed, and in how many minutes its lease runs out, or that it has
    not started to run. A contract names its holder, so a change to it goes to the holder as a need. *)

val wait_offer : ask -> (Lease.hold * float option) list -> string option
(** Pure. The [p8 wait] that a refused ask offers: the files refused, and for a contract the card that holds it,
    once each; none when nothing was refused. *)

val back : ask -> Lease.seen -> now:float -> term:int -> Lease.hold -> Lease.outcome -> Card_types.handback
(** The global type Handback a card whose lease ran out carries: who held it, who took it, why, and its last flash. *)

val ended :
  ask -> Lease.hold -> taken:string list -> Card_types.card -> Card_types.handback -> Lease.outcome ->
  Card_types.card * Event_types.event_body * string * string
(** The card, the event, the event's subject and the line said, for a card one of whose leases ran out, [taken]
    being the files the ask takes from it. Handed back: open, no holder, keeping every file but those taken, so a put
    is never left with no owner. Closed: done. Carried: the card as it was, less the files taken. *)

val granted : ask -> Card_types.card -> now:float -> Card_types.card
(** The card as the grant leaves it: a claim takes it, an extension grows its surface, a lease adds its files and
    contracts, a release removes its files. *)

val lease_path : project:string -> Lease.thing -> string
(** Pure. Where the board keeps the one file of a lease: [<project>/leases/files/<path>.json] for a file,
    [<project>/leases/contracts/<module>.json] for a contract. *)

val leases : ask -> Card_types.card -> project:string -> Board.lease list
(** Pure. The lease files a grant writes in the commit of its card: one naming the card and its holder for each thing a
    claim or an open takes, and the removal of each file a release gives back. Two clones that grant one thing at once
    both change its one file, so the sync of the second drops its whole grant. *)

val kept : ask -> Card_types.card -> bool
(** Pure. Whether the card as the board now holds it carries what the ask was granted: after a sync, a grant another
    clone won first is no longer there. *)

val grant_event : ask -> Event_types.event_body * string
(** The event a grant leaves on the board, and its subject. *)

val refused_event : ask -> Lease.hold * float option -> Event_types.event_body * string
(** The event a refused ask leaves, naming the first thing refused and its minutes left: [occupied], with the file's
    path or the contract's module, and for an extension the [extend] it was. *)
