(** The ground a scenario runs on: a scratch project founded with the real tool, a bare origin it shares, one clone
    for each agent and one for the harness. Shell only: it talks to the tool, Git and the file system. *)

type tool = {
  p8 : string list;  (** the command line that runs the tool: the interpreter and [tools/p8.py] of this repository *)
  p8b : string;  (** the builder the tool asks, the one this repository built *)
}

type t = {
  dir : string;  (** the folder that holds everything below; removed by {!remove} *)
  origin : string;  (** the bare origin *)
  trunk : string;  (** the harness's own clone, for rewriting origin and for the checks at the end *)
  clones : (string * string) list;  (** each agent with its clone *)
  clock_file : string;  (** the file P8_CLOCK names when the scenario's clock is virtual *)
  founding : string;  (** the commit of main the scenario starts from *)
  project : string;  (** the project's name, as its events carry it *)
  tool : tool;
}

val tool : repo:string -> tool
(** The tool and builder of the repository at [repo]. *)

val env : t -> Scenario.clock -> offline:bool -> string array
(** The environment of one agent's command: the machine's, less anything that would point Git or the tool
    elsewhere, with a Git identity, the builder first on PATH, P8_CLOCK when the clock is virtual and P8_OFFLINE
    when the agent is offline. *)

val make : tool -> Scenario.t -> now:float -> (t, string) result
(** Found the project of a scenario: init with its modules, each built with a plain [build()] unless the scenario writes it, its arrows, cards, settings and files, the design
    committed, the board opened, pushed to a new bare origin, and cloned once for each agent. [delivery.pull_requests]
    is false, so landing is a push of main. The clock file is written with [now]. *)

val run_in : t -> dir:string -> string list -> (string, string) result
(** Run a command in a folder with the machine's environment cleaned as for an agent, and give what it printed; an
    error, with what it printed, when it fails. *)

val clone_of : t -> string -> string
(** The clone of an agent. *)

val remove : t -> unit
