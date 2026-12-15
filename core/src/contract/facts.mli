(** What is true of a project's files, with no judgement. {!Contract} judges it.

    The core reads what needs no language: which files are the project's, the lines of each text, and its OCaml sources.
    A language pack reads the files of its language, the ones the core names to it, through its [facts] verb (see
    PROTOCOL.md). *)

type import = {
  name : string;  (** the imported name as written in the source, for example [shop.store.interface] *)
  path : string option;
      (** the file of this project the import names, or the folder when it names one. [None] when it lands outside *)
  fake : bool;  (** whether the import brings in a fake *)
}

type func = { line : int; name : string; untyped : string list;  (** the parameters with no type *) return_typed : bool; lines : int; branches : int }

type source = {
  path : string;  (** relative to the project root, as every path here *)
  unparsed : string option;  (** why the file could not be read, when it could not *)
  imports : import list;
  tests : int;  (** how many tests it holds. 0 for a file the language's test runner does not collect *)
  functions : func list;
  literals : Ocaml_text.literal list;  (** its string literals with their lines. Comments and docstrings are none *)
  env : string list;  (** the environment variables it reads or sets by a literal name *)
  said : string option;  (** the docstrings of its functions, none for a language that has none *)
  promises : (string * string) list option;
      (** each public name the file binds, with what it promises: its signature as written; none from a pack that does not say *)
}

type text = { text_path : string; text_lines : int }

type t = {
  paths : string list;  (** every file the check judges, sorted *)
  texts : text list;  (** the text files among them, whatever they hold *)
  sources : source list;  (** the source files among them, sorted by path *)
  refused : string list;  (** what the host would say of the workflows among them that it will not load, a line each *)
}

val source : string -> source
(** Pure. A source file at this path of which nothing is known yet. *)

val ocaml : string -> string -> source
(** Pure. [ocaml path text]. Its types are the compiler's to judge, so each function is typed. A test, named [test_*.ml]
    or [*_test.ml], gives no function: the caps on functions judge the code a project builds. *)

val text : string -> string -> text option
(** Pure. [text path content], or [None] for what is not text: it is not UTF-8, or it holds a zero byte. *)

val of_json : asked:string list -> Jx.t -> (source list, string) result
(** Pure. Reads the response of a pack's [facts] verb. An error when an entry lacks a field the rules need, or when a
    file the pack was asked about is not in it: a file nobody read would pass every rule. *)

val is_file : string -> bool
(** Whether a path is there and is no folder. *)

val listed : Project.t -> (string list, string) result
(** Every file of the project that a commit holds or could take: those Git tracks and the new ones it does not ignore,
    so no rule is dodged by a file that was never staged. A folder with a schematic of its own is another project and
    is left out, and so is a file that is not on disk. *)

val gather : ?pack:string -> Project.t -> folder:string -> string list -> (t, string) result
(** The facts of these files, read in [folder]: the project's root, or a folder laid out as it is. Every installed pack
    whose language they hold is asked, or the one that is named. With none of its files there, no pack is needed.
    [refused] is left empty. *)

val workflows : Project.t -> string list -> string list * string list
(** What the script that ships beside the packs, [ci/check-workflows.sh], refuses of the workflows among these files,
    and a note when there are workflows and no script to judge them. *)
