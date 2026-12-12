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

type test_file = {
  test_path : string;  (** a tracked file the language's test runner collects, relative to the project root *)
  test_count : int;  (** how many tests it holds *)
}

type text = {
  text_path : string;  (** a tracked text file of this project, whatever it holds *)
  text_lines : int;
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

type facts = {
  paths : string list;  (** every file the check judges, relative to the project root *)
  files : file list; tests : test_file list; texts : text list; functions : func list;
}

val facts_of_json : Jx.t -> (facts, string) result
(** Pure. Reads the response of a pack's [facts] verb. Fails on an entry that lacks a field the rules need, and on facts that
    lack one of the five lists: a pack that reports no test files or no text files would pass every cap. *)

(** {1 Settings} *)

type settings = {
  cap_per_surface : int;
  typed : bool;
  max_function_lines : int;
  max_branches : int;
  max_file_lines : int;
  uncapped_kinds : string list;  (** kinds of file the cap on lines leaves out: [json], [lock] *)
}

val default_settings : settings
(** What holds when a project sets nothing: a cap of 6, typed, 40 lines and 10 branches for a function, 300 lines for a
    file, and the kinds [json] and [lock] left out of the cap on lines. *)

val settings_of_config : Schematic.config -> settings
(** Pure. A setting the project does not give, or gives as something other than a whole number above zero (a
    boolean for [typed]), takes its default. *)

(** {1 The judgement} *)

type rule =
  | No_module  (** a judged file that no module owns, when the schematic says which module owns which file *)
  | Two_modules  (** a judged file that two modules own *)
  | By_hand  (** a pattern in a module's files or homes, or a card with a box written by hand *)
  | Unparsed  (** a file the pack could not read *)
  | Fake  (** built code imports a fake *)
  | Missing_arrow  (** an import of another module with no arrow for it in the schematic *)
  | Behind_interface  (** an import of another module that does not go through its interface *)
  | Over_cap  (** more gating tests on a module than [cap_per_surface], counted over every test file that gates it *)
  | File_too_long  (** a tracked text file longer than [max_file_lines], of a kind not in [uncapped_kinds] *)
  | Untyped  (** a parameter or a return with no type, when [typed] is set *)
  | Too_long  (** a function longer than [max_function_lines] *)
  | Too_branched  (** a function with more branches than [max_branches] *)

type violation = { rule : rule; where : string; what : string }

val message : violation -> string
(** [where ^ ": " ^ what]: the line a person reads, worded as [tools/p8.py check] words it. *)

val judge : Schematic.t -> settings -> facts -> violation list
(** Pure, no I/O. The violations in a fixed order: paths in the order given, then the patterns and boxes of the
    schematic; then files in the order given, each with its imports in the order
    given; then modules over the test cap in order of id; then text files in the order given; then functions in the order given, and for one function untyped
    parameters, untyped return, length, branches.

    - Imports are judged only for a file that belongs to a module. An import of the file's own module is free.
    - A module whose layer is [aspect] may be imported by any module with no arrow, through its interface only.
    - A file belongs to the module that lists it by its path, or else to the module whose home folder it sits in,
      the deepest home winning. A schematic that gives no module a file or a home is not judged for jurisdiction.
    - A test file gates the module whose home folder it sits in, the deepest home winning, or else the module that
      lists it by its path. A test file in no module gates nothing.
    - An import across a missing arrow is reported as that alone, whatever path it takes. *)

val outcome : violation list -> Stage.outcome
(** Pure. Pass with "schematic and code agree" when the list is empty. Otherwise Fail with "<n> problems" and one
    [message] per violation as the detail. *)

(** {1 For a stage} *)

val check : Project.t -> Pack.t -> Stage.outcome
(** The whole check for one project: ask the pack for [facts], judge them against the project's schematic and
    settings, and say how it went. A pack that fails, or facts that cannot be read, is a Fail carrying the reason.
    This is the only function here that does I/O, and the one a check stage calls. *)
