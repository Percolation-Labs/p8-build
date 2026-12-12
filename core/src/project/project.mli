(** One project on disk: where it is, which repository holds it, and what its schematic and settings say. *)

type t = {
  root : string;  (** the folder holding [.p8/schematic.json] *)
  repo : string;  (** top of the Git working tree *)
  git_dir : string;
  schematic : Schematic.t;
  config : Schematic.config;
}

val load : string -> (t, string) result
(** Find the project at or above the given folder and read it. *)
