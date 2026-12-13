(** The site: a static, read-only view of one project. One data file holds everything the core knows,
    and one page draws it. The page is kept in [core/site] as a shell and its parts, each a file
    under the cap, and written as one file. The page runs nothing. Opened from disk it asks no server for anything. Served over http
    it also reads the live state of the board, named in the [state] field of the data, and the progress agents flash
    onto the signal branch, named in the [signal] field. The page opens on who is working now. *)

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
  flashed : string list;  (** the agents with a file on the signal branch, the only ones the page reads *)
  stated : bool;  (** whether the board branch holds [<project>/state.json], the live state the page reads *)
  topology : Played.edge list * Played.thing list;  (** the edges and the things the schematic draws *)
}

val data : inputs -> Jx.t
(** Pure. The whole data value. See the README for its fields. The facts of the history and the last progress of
    each card are read off the events once, so the cost is what the project holds and not cards times events. *)

val files : string list
(** The names written: [data.json], [data.js], [index.html]. *)

val data_js : Jx.t -> string
(** Pure. The same value as a script that assigns it to [window.P8_DATA], for a page opened from disk. *)

val inline : shell:string -> parts:(string * string) list -> string
(** Pure. The shell with each part it names as a file set inside it: a stylesheet as a style element, a script as
    an inline script. A file the shell names that is not a part, such as [data.js], is left named. *)

val page : string
(** The page written as [index.html]: the shell of [core/site] with every part inside it, so it is one file. *)

val write : dir:string -> Jx.t -> unit
