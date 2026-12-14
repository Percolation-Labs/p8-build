(** The contract judgement: does the code agree with the schematic and the settings?

    The rules live here, once, for every language. {!Facts} says what is true of the files, and [judge] turns that into
    violations. *)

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
(** Pure. A setting the project does not give takes its default, and so does one whose value it may not take, which
    [judge] reports as {!Bad_setting}. *)

(** {1 The judgement} *)

type rule =
  | Nothing_judged  (** Git listed files, and the project's schematic is not among them *)
  | Bad_setting  (** a setting of the check with a value it may not take *)
  | No_module  (** a judged file that no module owns, when the schematic says which module owns which file *)
  | Two_modules  (** a judged file that two modules own *)
  | By_hand  (** a pattern in a module's files or homes, or a card with a box written by hand *)
  | Unparsed  (** a file of the package the pack could not read *)
  | Fake  (** built code imports a fake *)
  | Undeclared  (** an import of the project's own code that lands in no module *)
  | Missing_arrow  (** an import of another module with no arrow for it in the schematic *)
  | Behind_interface  (** an import of another module that does not go through its interface *)
  | Undrawn  (** a thing two modules touch that the schematic does not draw, or draws wrongly: see {!Crossings} *)
  | Over_cap  (** more gating tests on a module than [cap_per_surface], counted over every test file that gates it *)
  | File_too_long  (** a text file longer than [max_file_lines], of a kind not in [uncapped_kinds] *)
  | Untyped  (** a parameter or a return with no type, when [typed] is set *)
  | Too_long  (** a function longer than [max_function_lines] *)
  | Too_branched  (** a function with more branches than [max_branches] *)
  | Refused_by_host  (** a workflow the host will not load *)

type violation = { rule : rule; where : string; what : string }

val message : violation -> string
(** [where ^ ": " ^ what]: the line a person reads. It opens with the file or files it is about. *)

val judge : Schematic.t -> Schematic.config -> Facts.t -> violation list
(** Pure, no I/O. The violations in a fixed order: settings; paths, then the patterns and boxes of the schematic; the
    sources, each with its imports in the order given; crossings; modules over the test cap in order of id; text files;
    functions, and for one function untyped parameters, untyped return, length, branches; workflows.

    - Imports are judged only for a file of the package that belongs to a module. An import of its own module is free.
    - A module whose layer is [aspect] may be imported by any module with no arrow, through its interface only.
    - A module whose layer is [composition] wires the others: it may reach behind an interface, and needs the arrow.
    - An import across a missing arrow is reported as that alone, whatever path it takes.
    - A pack's functions are judged in the package, OCaml's wherever they are. A test gates the module
      {!Ownership.gated} says. *)

(** {1 For a stage} *)

type answer = {
  violations : violation list;
  notes : string list;  (** what to know beside the verdict: what was not judged, and what to do with a hole *)
}

val check : ?pack:string -> Project.t -> (answer, string) result
(** The whole check for one project: gather the facts of its files and judge them. An error when Git or a pack cannot
    answer, with the reason. [pack] names the one language pack to ask. *)

val check_caps : ?pack:string -> Project.t -> folder:string -> string list -> (answer, string) result
(** The caps on files and functions alone, for these files as they are in [folder], which is laid out as the project
    is: what [check] will say of them once they are shared. *)

val outcome : violation list -> Stage.outcome
(** Pure. Pass with "schematic and code agree" when the list is empty. Otherwise Fail with "<n> problems" and one
    [message] per violation as the detail. *)
