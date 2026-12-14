(** What one board commit holds, read once: what every rule of {!Watch} and of [p8b waits] is a pure function of. *)

type t = {
  project : Project.t;
  now : float;  (** the time, as {!Clock.now} reads it, in seconds *)
  at : string option;  (** the board commit, none for a board not begun *)
  changed : (string * string) list;  (** files a commit not made yet changes, as path and blob, read on top of [at] *)
  cards : Card_types.card list;  (** every card, the parked ones too *)
  events : Git.event list;  (** the oldest first *)
  flashes : Flash_types.flash list;  (** the latest of each agent, none read when no card is in hand *)
  worked : (string * float) list;  (** by card, when its scratch space last changed on this machine *)
}

val read :
  Project.t -> at:string option -> changed:(string * string) list -> event:string option -> worked:(string * float) list ->
  (t, string) result
(** The board as the commit [at] leaves it, with each file of [changed] and then the [event], one line of JSON, read on
    top: the board as a commit not made yet leaves it. An error when any of it cannot be read. *)

val files : t -> folder:string -> (Jx.t list, string) result
(** Each JSON file directly in a folder of the project on the board, such as [needs], as this moment holds it. *)
