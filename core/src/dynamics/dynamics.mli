(** The system's dynamics as claims: sequences of board events declared over the topology, checked against what the
    board recorded. Every instance of a sequence either fits the trace or is an escape, and an escape is named by the
    first step that did not fit, with its time, card and agent.

    An instance is one holding: one card in the hands of one holder. Every step of an instance is about that card and
    that holder, read from each event in the global type [Event]: a refused ask names the card that held the module and
    its holder, a hand-back the card and the agent that held it.

    Pure: no processes and no Git. The caller reads the board's events and passes them in. *)

type by =
  | Holder  (** the step is the holder's own act on its card *)
  | Other  (** the step is another agent's act on the holder's card, such as asking for one of its modules *)
  | Anyone

type place =
  | Opens  (** the step starts an instance; once one is open for the card and holder, it repeats inside it *)
  | Within  (** the step happens inside an open instance, any number of times *)
  | Closes  (** the step ends the instance *)

type bound =
  | Lease_running  (** the holder was heard from on the card within the lease term, or never, so its lease still ran *)
  | Lease_run_out  (** the holder had been heard from on the card, and had been silent past the lease term since *)

type step = {
  name : string;
  kinds : Git.kind list;  (** the kinds of event that can be this step *)
  by : by;
  place : place;
  needs : step list;  (** steps that must have happened earlier in the same instance *)
  bound : bound option;  (** the time this step must keep to, measured from the holder's last sign on the card *)
}
(** One step of a sequence. *)

type sequence = { title : string; steps : step list }
(** A declared order of steps. An event is the first step whose kinds name its kind and whose [by] it fits. *)

val lifecycle : sequence
(** A card in one holder's hands: claim; puts; a verified commit, recorded as [verified] then [commit]; and it closes
    as [done], which needs a [verified] and a [commit] before it, or as a hand-back. *)

val handover : sequence
(** A lease and its end: claim; any other agent's ask for one of the card's modules is refused only while the
    holder's lease runs; the card is taken over (handed back, or closed by the asker) only once the holder has been
    silent past the term; or the holder closes or hands back the card itself. *)

val declared : sequence list
(** Every sequence the system claims: {!lifecycle} and {!handover}. *)

type moment = { step : string; t : float; actor : string }
(** One step of an instance as it happened: which step, when, and the agent that recorded it. *)

type escape =
  | Unopened of string  (** the step came for a card and holder with no instance open, such as a done with no claim *)
  | Too_early of { step : string; needs : string }  (** the step came before a step it needs *)
  | Lease_had_run_out of { step : string; quiet : float }
      (** the step needs the lease running, but the holder had been silent this many minutes, past the term *)
  | Lease_still_ran of { step : string; quiet : float option }
      (** the step needs the lease run out, but the holder had been silent only this many minutes, or never heard *)

type fault = { at : float; actor : string; escape : escape }
(** The first step of an instance that did not fit: when it was recorded, by whom, and why it does not fit. *)

type verdict =
  | Fits of string  (** closed by the step named, every step in order and in time *)
  | Running of string  (** still open at the end of the record, every step so far fits; the last step named *)
  | Escaped of fault

type instance = {
  sequence : string;  (** the title of its sequence *)
  card : string;
  holder : string;
  opened : float;  (** when its first step was recorded *)
  moments : moment list;  (** its steps as they happened, oldest first *)
  verdict : verdict;
}
(** One instance of a sequence: one card in one holder's hands, and whether it fits. *)

type report = { instances : instance list; unread : (float * string) list }
(** Every instance, in the order each was opened, and each event the global type [Event] refused, with its time and
    why, so an event that could not be read is never taken for one that did not happen. *)

val check : term_minutes:int -> sequence list -> Git.event list -> report
(** [check ~term_minutes sequences events]: every instance of every sequence in the events, which are the board's,
    oldest first. The holder's last sign on a card is its newest event naming that card, before the step measured. *)

val escape_words : escape -> string
(** Pure. An escape in words, as a report prints it. *)
