(** Waits beside the repository for messages on the board and hands each over as it arrives.

    A message is a commit on [p8-board], so anyone who can push to origin can write one, from any machine. This asks
    origin where the board is, which is one small question, and fetches only when it moved. It keeps nothing in
    memory between two looks: the last commit it handed over is a ref of this clone. *)

type t

val start : Project.t -> names:string -> (t, string) result
(** [names] is the agent that listens and, after commas, the other names it answers to. Refused for a name that could
    not be part of a ref. *)

val wanted : string list -> Git.event -> bool
(** Pure. Whether a message is for one of these names: sent to it or to all, by someone else. Who answers to
    [coordinator] also gets what the supervisor says, asks or steers whoever it is sent to, and a note or a steer
    sent to nobody, so a wrong name or a missing one loses nothing. A receipt is for nobody. *)

val line : Git.event -> string
(** Pure. A message on one line, whatever its text holds. *)

val look : t -> (string -> unit) -> (int, string) result
(** Hand over, through the function given, every message since the last look, the oldest first, and answer each with a
    receipt on the board. How many there were. The first look of a name that never listened here only marks the place
    to start from. A message counts as handed over once the function returned, so one that was cut off comes again. *)

val run : t -> every:float -> once:bool -> int
(** Look until stopped, every so many seconds, and print what comes: the exit code. With [once] it ends after the
    first look that found something, which is what wakes an agent that waits for a command to end. It also ends when
    the process that started it is gone, because a message printed to nobody would be lost. One listener for a name. *)
