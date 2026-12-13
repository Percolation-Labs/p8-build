(** The schematic and the settings of one project, read from [.p8/schematic.json] and [.p8/config.json]. *)

type module_ = { id : string; name : string; layer : string; tier : string option; prefix : string }
type card = { card_id : string; module_id : string; title : string; box : string list }

type t = {
  name : string;
  package : string;
  about : string;
  status : string;
  tiers : string list;
  modules : module_ list;
  arrows : (string * string) list;  (** (from, to): [from] may import the interface of [to] *)
  cards : card list;
  raw : Jx.t;  (** the file as read, passed to the language pack unchanged *)
}

type config = {
  testing_mode : string option;
  cap_per_surface : int option;
  typed : bool;
  max_function_lines : int option;
  max_branches : int option;
  pack : string option;  (** name of the language pack, when the project names one *)
  raw_config : Jx.t;
}

val of_string : default_name:string -> string -> (t, string) result
(** Fails when the text is not JSON, has no package, or an arrow or a card names a module that is not drawn. *)

val config_of_string : string -> (config, string) result
val no_config : config

val find_root : string -> string option
(** The nearest folder at or above the given one that holds [.p8/schematic.json]. *)

val load : string -> (t * config, string) result
(** Read both files from a project root. A missing config file is [no_config]. *)

val finished : t -> Jx.t list -> card list
(** Pure. The cards that are done on the board, given as its card files, and no longer in the drawing: p8 cut takes a
    card out when it is done, and the board keeps it. In the order of the board. *)

val module_of_prefix : t -> string -> module_ option
