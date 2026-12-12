(** The contract judgement: does the code agree with the schematic and the settings?

    The rules live here, once, for every language. A language pack reports plain facts about the code through its
    [facts] verb (see PROTOCOL.md) and judges nothing. [judge] turns those facts into violations. *)

(** {1 Facts, as a pack reports them} *)

type import = {
  name : string;  (** the imported name as written in the source, for example [shop.store.interface] *)
  target : string option;  (** the module of this project the import lands in. [None] when it lands outside the package *)
  through_interface : bool;  (** whether the import goes through the interface of [target] *)
  fake : bool;  (** whether the import brings in a fake *)
}

type file = {
  path : string;  (** relative to the project root *)
  module_id : string option;  (** the module the file belongs to. [None] for a file of the package that is in no module *)
  imports : import list;
  unparsed : string option;  (** why the pack could not read the file, when it could not *)
}

type surface = {
  surface : string;  (** the module whose interface the tests gate *)
  where : string;  (** where its gating tests are kept, relative to the project root *)
  gating_tests : int;
}

type func = {
  file : string;
  line : int;
  name : string;
  untyped : string list;  (** the parameters with no type. Empty when every parameter is typed *)
  return_typed : bool;
  lines : int;
  branches : int;
}

type facts = { files : file list; surfaces : surface list; functions : func list }

val facts_of_json : Jx.t -> (facts, string) result
(** Pure. Reads the response of a pack's [facts] verb. Fails on an entry that lacks a field the rules need. *)

(** {1 Settings} *)

type settings = { cap_per_surface : int; typed : bool; max_function_lines : int; max_branches : int }

val default_settings : settings
(** What holds when a project sets nothing: a cap of 6, typed, 40 lines, 10 branches. *)

val settings_of_config : Schematic.config -> settings
(** Pure. A setting the project does not give, or gives as something other than a whole number above zero (a
    boolean for [typed]), takes its default. *)

(** {1 The judgement} *)

type rule =
  | Unparsed  (** a file the pack could not read *)
  | Fake  (** built code imports a fake *)
  | Missing_arrow  (** an import of another module with no arrow for it in the schematic *)
  | Behind_interface  (** an import of another module that does not go through its interface *)
  | Over_cap  (** more gating tests on a surface than [cap_per_surface] *)
  | Untyped  (** a parameter or a return with no type, when [typed] is set *)
  | Too_long  (** a function longer than [max_function_lines] *)
  | Too_branched  (** a function with more branches than [max_branches] *)

type violation = { rule : rule; where : string; what : string }

val message : violation -> string
(** [where ^ ": " ^ what]: the line a person reads, worded as [tools/p8.py check] words it. *)

val judge : Schematic.t -> settings -> facts -> violation list
(** Pure, no I/O. The violations in a fixed order: files in the order given, each with its imports in the order
    given; then surfaces in the order given; then functions in the order given, and for one function untyped
    parameters, untyped return, length, branches.

    - Imports are judged only for a file that belongs to a module. An import of the file's own module is free.
    - A module whose layer is [aspect] may be imported by any module with no arrow, through its interface only.
    - An import across a missing arrow is reported as that alone, whatever path it takes. *)

val outcome : violation list -> Stage.outcome
(** Pure. Pass with "schematic and code agree" when the list is empty. Otherwise Fail with "<n> problems" and one
    [message] per violation as the detail. *)

(** {1 For a stage} *)

val check : Project.t -> Pack.t -> Stage.outcome
(** The whole check for one project: ask the pack for [facts], judge them against the project's schematic and
    settings, and say how it went. A pack that fails, or facts that cannot be read, is a Fail carrying the reason.
    This is the only function here that does I/O, and the one a check stage calls. *)
