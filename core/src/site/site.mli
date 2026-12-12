(** The site: a static, read-only view of one project. One data file holds everything the core knows,
    and one page draws it. The page runs nothing. Opened from disk it asks no server for anything. Served over http
    it also reads the progress agents flash onto the signal branch, named in the [signal] field of the data. *)

type inputs = {
  generated : string;  (** UTC time, ISO 8601 *)
  commit : string option;  (** the commit the site was built from *)
  schematic : Schematic.t;
  config : Schematic.config;
  board : Jx.t list;  (** the card files at the tip of the board *)
  events : Git.event list;
  trunk : Git.commit list;
  clauses : Clause.state;
  stages : Stage.report list;  (** the stages that ran before this one in the same build *)
  faults : (string list * Faults.fault list) option;  (** every gating test, and the latest planted faults *)
  trunk_builds : Git.event list;  (** every recorded build of the trunk, from the [p8-builds] branch *)
  last_trunk : Jx.t option;  (** what the trunk stage found in this build *)
}

val data : inputs -> Jx.t
(** Pure. The whole data value. See the README for its fields. *)

val files : string list
(** The names written: [data.json], [data.js], [index.html]. *)

val data_js : Jx.t -> string
(** Pure. The same value as a script that assigns it to [window.P8_DATA], for a page opened from disk. *)

val write : dir:string -> Jx.t -> unit
