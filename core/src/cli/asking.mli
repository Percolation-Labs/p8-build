(** [p8b claim] and [p8b extend]: an ask for modules, decided once by {!Lease.ask} and written once by {!Board}.

    Each run syncs the board, reads its cards, its events, the flashes and the trunk's [Card:] trailers, and asks the
    lease once. Every card whose lease ran out is written once: handed back open with no holder, or closed when its
    work is in. Then the claim or the extension is written by compare-and-swap, the board is synced again and the
    verdict is said in plain words. A refusal says when each holder's lease runs out, so nobody asks in a loop. *)

type ask = {
  card : string;
  agent : string;
  module_ : string option;  (** the module an extension asks for; none for a claim, which asks for the card's surface *)
  why : string;
  worked : (string * float) list;
      (** by card, when its scratch space last changed on this machine, as the Python tool measures it; empty when
          p8b is run alone, which then hears a holder by its events and flashes only, as another machine does *)
  state_by : string list;
      (** the command of the tool that writes the board's state.json, word for word (its interpreter, then its p8.py),
          run as [<command> state-file] for every board commit this ask makes so each carries a current one; empty when
          p8b is run alone, which leaves state.json as its parent holds it *)
}

val parse : string list -> (string * ask, string) result
(** Pure. Reads [claim <card> --agent A] or [extend <card> <module> --agent A --why W], each with
    [--worked <card>=<seconds>,...], [--state-by WORD] once for each word of the state writer's command, and
    [--project DIR], into the project folder and the ask. *)

val usage : (string * string) list
(** Pure. Each of the two commands with one line of help. *)

val term : Jx.t -> int
(** Pure. [flow.lease_minutes] from the settings as read, 25 when it is missing or not a positive whole number. *)

val step_cap : Jx.t -> term:int -> int
(** Pure. [flow.step_cap_minutes] from the settings as read: the longest a declared step holds a lease, in minutes from
    when it was declared; four times the term when it is missing or not a positive whole number. *)

val refusal : Lease.seen -> now:float -> Lease.hold * float option -> string
(** Pure. What a refused ask is told about one module: who holds it on which card, when that holder was last heard
    from there, the step it declared if that step has not passed, and in how many minutes its lease runs out, or
    that it has not started to run. *)

val run : Project.t -> ask -> int
(** Ask and say the verdict. 0 granted, 1 refused by a rule of the card (none such, done, not held by the agent, no
    such module), 3 occupied: the card is in other hands or a module is held on a lease that still runs. *)
