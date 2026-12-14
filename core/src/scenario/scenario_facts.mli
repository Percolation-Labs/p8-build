(** What origin and the clones hold once a scenario has run, read from Git and the file system once, at the edge,
    into these types. Shell: the judging is {!Scenario_judge}'s. *)

type held = {
  card : string;
  owner : string option;
  status : Card_types.status;
  surface : string list;
  files : string list option;  (** the files it holds a lease on, where the tool leases files *)
  contract : string list option;  (** the modules whose contract it holds, where the tool leases contracts *)
}
(** One card as the board held it. *)

type snapshot = { t : float; cards : held list }
(** Every card of the board after one board commit, with that commit's event time. *)

type takeover = { at : float; card : string; held_by : string; by : string }
(** A lease that ended in another's hands: a [handed_back] event whose taker is not the holder. *)

type recorded = { card : string; agent : string; commit : string; patch : string option }
(** A [commit] event on the board, with the patch id of its commit in the agent's clone when the clone has it. *)

type landed = { sha : string; card : string option; agent : string option; cut : string option; patch : string option }
(** A commit on origin's main since the founding, with the trailers p8 commit writes, and [cut] with the card a
    cutting commit draws, which p8 cut writes instead. *)

type written = { kind : Git.kind; agent : string option; card : string option; path : string option }
(** One event on origin's board. *)

type build = Green | Red of string list  (** the failing lines the tests printed *)

type copy = { clone : string; card : string; path : string; text : string }
(** A file left in a scratch space. *)

type t = {
  snapshots : snapshot list;  (** oldest first *)
  takeovers : takeover list;
  recorded : recorded list;
  landed : landed list;  (** oldest first *)
  written : written list;
  build : build;
  built_at : float;  (** virtual time the trunk build ended: the run's end plus what the build took *)
  copies : copy list;
  blobs : string list;  (** every blob any clone or origin holds in any ref, sorted *)
  on_trunk : (string * string) list;  (** each path an agent wrote, with the text origin's main holds there *)
  founded : (string * string) list;  (** each path an agent wrote, with the text the founding held there *)
  rounds : (string * int list) list;
      (** by agent, the rounds of fetch and push each of its board writes took, as the tool tallies them in the clone *)
  shared : (string * string) list;  (** each path an agent wrote, with the text a clone's working folder holds there *)
}

val read : Scenario_world.t -> Scenario_run.t -> (t, string) result
(** Read everything above. The trunk build is the project's tests on origin's main, run in the harness's clone. *)

val blob_of : Scenario_world.t -> string -> (string, string) result
(** The name Git gives a text as a blob. *)
