(** [p8b claim], [extend], [open] and [release]: an ask for files and contracts, decided once by {!Lease.ask} and
    written once by {!Board}.

    Each run syncs the board, reads its cards, its events, the flashes and the trunk's [Card:] trailers, and asks the
    lease once. Every card whose lease ran out is written once: handed back open with no holder, or closed when its
    work is in. Then the claim or the extension is written by compare-and-swap, the board is synced again and the
    verdict is said in plain words. A refusal says when each holder's lease runs out, so nobody asks in a loop. *)

type ask = Asking_words.ask
(** One ask: the card, the agent, what it wants, and what the Python tool measured. *)

val parse : string list -> (string * ask, string) result
(** Pure. Reads [claim <card> --agent A], [extend <card> <module> --agent A --why W], [open <card> --agent A] with
    [--file P] or [--contract M] once for each thing, or [release <card> --agent A --file P... --why W], each with
    [--worked <card>=<seconds>,...], [--state-by WORD] once for each word of the state writer's command, and
    [--project DIR], into the project folder and the ask. *)

val usage : (string * string) list
(** Pure. Each of the four commands with one line of help. *)

val worked : string -> ((string * float) list, string) result
(** Pure. Reads what [--worked] was given: by card, when its scratch space last changed, as the tool that asks saw it. *)

val term : Jx.t -> int
(** Pure. [flow.quiet_minutes] from the settings as read: how long a holder may be quiet before it counts as stopped
    and its leases free; 10 when it is missing or not a positive whole number. *)

val step_cap : Jx.t -> int
(** Pure. [flow.step_cap_minutes] from the settings as read: the longest a declared step holds a lease, in minutes from
    when it was declared; 100 when it is missing or not a positive whole number. *)

val refusal : Lease.seen -> now:float -> Lease.hold * float option -> string
(** Pure. {!Asking_words.refusal}. *)

val run : Project.t -> ask -> int
(** Ask and say the verdict. 0 granted, 1 refused by a rule of the card (none such, done, not held by the agent, no
    such module), 3 occupied: the card is in other hands or a module is held on a lease that still runs. *)
