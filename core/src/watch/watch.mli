(** Waits beside the repository for messages on the board and hands each over as it arrives. Who answers to
    [coordinator] is also told of an agent that stopped with a card in hand, and of finished work that was never
    delivered, and of an open card that nobody took in time.

    A message is a commit on [p8-board], so anyone who can push to origin can write one, from any machine. This asks
    origin where the board is, which is one small question, and fetches only when it moved. What has to
    outlast it is two refs of this clone: the last commit it handed over, and the idle cards it told of. *)

type t

val start : ?state_by:string list -> Project.t -> names:string -> (t, string) result
(** [names] is the agent that listens and, after commas, the other names it answers to. Refused for a name that could
    not be part of a ref. [state_by] is the tool's command, such as its interpreter and its p8.py, whose [state-file]
    writes the state file every receipt carries, as every other board commit does; with none, a receipt carries the
    state file of the commit it is made on. *)

val wanted : string list -> Event_types.event -> bool
(** Pure. Whether a message, read into the global type Event, is for one of these names: a note, a steer or a need,
    sent to it or to all, by someone else. Who answers to
    [coordinator] also gets what the supervisor says, asks or steers whoever it is sent to, and a note or a steer
    sent to nobody, so a wrong name or a missing one loses nothing. A receipt is for nobody. *)

val line : Event_types.event -> string
(** Pure. A message on one line, whatever its text holds. *)

val look : ?now:float -> t -> (string -> unit) -> (int, string) result
(** Hand over, through the function given, every message since the last look, the oldest first, and answer each with a
    receipt on the board, the case seen of the global type Event. How many there were. A message that is not an
    Event is handed to who answers to [coordinator] as one line that says why, so the fault of its writer is seen.
    The first look of a name that never listened here only marks the place to start from. A message counts as handed over once the function returned, so one that was cut off comes again.

    After the messages, who answers to [coordinator] gets one line for each agent that gave no sign on its card for
    longer than [flow.quiet_minutes] at [now], past any step it declared, with the last it said itself, and that its work is finished when
    origin's trunk holds it. It is told of once
    for each silence. When this machine slept since the look before, every holder first gets those minutes again.

    Then it gets one line for each done card that has waited for delivery past the limit of [p8 status], as
    {!Watch_undelivered} judges it, after origin was asked for its trunk. A card is told of once for each closing.

    Then, once an open card has waited for an agent longer than [flow.card_minutes] at [now], as {!Watch_idle} judges
    it, it gets one line for that card and one for each that passes them soon, also at the first look and when the
    board did not move. A card is told of once for each time it became free to take, whoever starts the listener
    again, and telling writes nothing to the board. *)

val run : t -> every:float -> once:bool -> int
(** Look until stopped, every so many seconds, and print what comes: the exit code. With [once] it ends after the
    first look that found something, which is what wakes an agent that waits for a command to end. It also ends when
    the process that started it is gone, because a message printed to nobody would be lost. One listener for a name. *)
