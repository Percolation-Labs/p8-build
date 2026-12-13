(** One scripted agent of a scenario, as the run holds it: what it has still to do, what it is running, what it has
    open and how long it waited and on what. Pure: the run starts and collects the processes. *)

type wait_kind =
  | Blocked  (** refused: another holds what it asked for *)
  | Idle  (** waiting with nothing refused: origin's main moved under a landing *)

type wait = { kind : wait_kind; on : string; since : float; until : float }
(** One stretch of waiting, in virtual seconds. [on] is the holder, or what moved. *)

type write = { by : string; card : string; path : string; text : string; at : float }
(** A text an agent wrote into its scratch copy: the work that must never be lost. *)

type t = {
  name : string;
  dir : string;  (** its clone *)
  pending : Scenario.step list;  (** what is left to do, the next step first *)
  due : float;  (** the virtual time the next step may start *)
  offline : bool;
  gone : bool;  (** stopped or killed: it does nothing more and gives up nothing by itself *)
  opened : (string * string) list;  (** card and path of each file it has open *)
  waiting : (wait_kind * string * float) option;  (** a wait begun and not yet ended *)
  waits : wait list;  (** newest first *)
  refusals : int;
  first : float option;  (** when it first acted *)
  landed : float list;  (** when each of its landings succeeded, newest first *)
}

val make : name:string -> dir:string -> start:float -> Scenario.step list -> t
(** An agent with its own steps, in order; the first may start at [start] plus its [at]. *)

type command =
  | Run of string list  (** a command to start in the agent's clone *)
  | Run_in_trunk of string list  (** a command to start in the harness's clone *)
  | Nothing  (** the step needs no process *)

val command : p8:string list -> scenario:string -> founding:string -> t -> Scenario.step -> command
(** The command a step starts. A write starts [p8 open] only when the file is not open yet. *)

val scratch : t -> card:string -> path:string -> string
(** Where the agent's scratch copy of a file is. *)

val begin_wait : t -> wait_kind -> on:string -> now:float -> t
val end_wait : t -> now:float -> t
(** Close the wait in progress, if any, at [now]. *)

val advance : t -> start:float -> now:float -> t
(** The current step is finished at [now]: the next may start at [start] plus its [at], and not before [now]. *)

val waited : t -> wait_kind -> float
(** Seconds spent in waits of this kind. *)

val waited_on : t -> (string * float) list
(** Seconds blocked, by what the agent was blocked on. *)
