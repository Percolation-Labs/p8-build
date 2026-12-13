(** The one reading of the time for every lease, event and flash the core writes or judges.

    When the environment variable [P8_CLOCK] names a file, the time is the number of seconds since the epoch that
    file holds: a scenario run keeps a virtual now there and jumps it over idle time, so a lease keeps its real term
    and costs no real seconds. Otherwise it is the machine's clock. The Python tool reads it the same way
    ([gitio.now]). A duration, such as the seconds a stage took, is measured on the machine's clock and not here. *)

val variable : string
(** ["P8_CLOCK"]. *)

val now : unit -> (float, string) result
(** The time now. An error when [P8_CLOCK] is set and its file cannot be read or holds no number: a made-up time
    would decide a lease wrongly, so the caller stops. *)

val parse : string -> (float, string) result
(** Pure. The time a clock file's text holds, surrounding blanks ignored. *)
