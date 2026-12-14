(** A long p8b command's beat: while it runs, the agent that started it stays heard on its card (ADR M6), so a holder
    at work never counts as quiet and its leases never free under it. *)

type who = { agent : string; card : string }
(** Whose beat it is: the agent that gave the command, on the card it holds. *)

val every_secs : float
(** How often the beat flashes, in seconds: 45, well inside the 10 minutes of [flow.quiet_minutes]. The same as the
    tool's [heliograph.BEAT_SECS]. *)

val who : agent:string option -> card:string option -> (who option, string) result
(** Pure. The beat that [--agent] and [--card] ask for: none when neither is given, an error when only one is. *)

val progress_args : who -> Flash_types.flash list -> doing:string -> string list
(** Pure. The words of the [p8 progress] that renews [who]'s card: the step and the count of the agent's latest flash
    on that card, kept, or step 1 of 1 when it has none there, and what this command is [doing], which the tool flashes
    beside the agent's own words and never in their place. *)

val start : Project.t -> who -> doing:string -> (unit, string) result
(** Fork a process that runs [p8 progress] for [who] every {!every_secs} and ends when this process is gone. The
    flash is written by the tool, the one writer of [p8-now]. A failed flash is skipped; the next one tries again.
    An error when the process could not be forked. *)
