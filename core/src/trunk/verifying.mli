(** Verifying: one commit checked and tested in a clean copy of exactly itself, judged by that copy's own tool.

    The copy is a spare worktree of the commit. Its p8b is built from its own core and kept by the tree of core/, and
    a core that does not build or whose own tests fail is not verified. Inside it the copy's own p8b judges, as
    [p8b judge]: the schematic check, asked of the copy's own tool, then pytest on the tests the commit owes ({!Surface}), each test file's
    processor seconds measured by the plugin beside the tool's entry. *)

type verdict = {
  failure : string option;  (** why the work is not verified, or None when it is *)
  detail : string;
  secs : float;  (** processor seconds of the build and the tests *)
  summary : string;
}

val story_secs : float
(** The most processor seconds one test file may cost in a clean copy. *)

val verdict_of : string -> verdict option
(** Pure. A verdict as a tool printed it, newer or older: a field this one does not know is passed over. *)

val costly : (string * float) list -> string list
(** Pure. One line for each test file past {!story_secs}, the costliest first. *)

val quote : string -> string
(** Pure. A word as a POSIX shell reads it, quoted only where it must be. *)

val of_tool : tool:string -> root:string -> ?since:string -> ?tests:string list -> Surface.tier -> string -> verdict
(** The verdict on one commit of the project at [root], as p8b commit, follow and done ask it. The tool at [tool]
    judges where the copy holds no tool of its own. [tests] are run instead of the plan's, as [--tests] runs them. On
    a planned pass the content each test ran on is remembered. *)

val standing_of : tool:string -> root:string -> string -> string option
(** What a module's own tests said when they last passed here on the content they would run on now, as
    [p8b verify --standing] prints it, or None. *)

val usage : string * string

val main : string list -> int
(** [p8b verify]: the verdict on one commit as the last line, in JSON. On a pass the content each test passed on is
    remembered here. [--standing MODULE] prints what the module's tests said when they last passed on the content
    they would run on now, or exits 1. Exit 0 verified, 1 not, 2 when the words were not understood. *)

val judge_main : string list -> int
(** [p8b judge], run by {!main} inside the clean copy: the schematic check of the folder it runs in, then pytest on
    the tests named in P8_OWED, printed as one verdict in JSON. *)
