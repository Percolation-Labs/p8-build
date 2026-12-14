(** Run an external command and collect what it printed, and read and write files.

    What a command printed is reachable only through the [Ok] of {!run}. A trace, a report or a page therefore cannot
    be composed from the output of a command that failed unless the code said, in that branch, what to do about the
    failure: the compiler refuses every other shape. A caller that does want what a failed command printed reads it by
    name, through {!failure.printed}, so quoting a failed command is a decision in the text and not an oversight. *)

type output = {
  out : string;  (** what the command wrote on its output stream *)
  err : string;  (** what it wrote on its error stream *)
}
(** What one command wrote. *)

type ending =
  | Exited of int  (** it ran and ended with this status, which is never 0 *)
  | Signalled of int  (** a signal ended it *)
  | Not_started of string  (** the program could not be started, with what the system said *)
      (** Why a command did not end well. There is no case for ending well: that is the [Ok] of {!run}, so no status
          code stands in for success anywhere in the core. *)

type failure = {
  prog : string;  (** the program that was asked for *)
  args : string list;  (** the words it was given *)
  ending : ending;
  printed : output;
      (** what it wrote before it failed. Reading this field is how a caller says it means to quote a command that
          failed, as a trace does when it repeats Git's own words while naming no culprit. *)
}
(** A command that did not end well, with everything a reader needs in order to say so. *)

val run : ?stdin:string -> string -> string list -> (output, failure) result
(** [run prog args] waits for the command to end. [Ok] carries what it printed, [Error] why it failed and what it
    printed before it did. Nothing else it answers with says whether the command worked. *)

val ending_line : ending -> string
(** Pure. How a command ended, in words: [exit 2], [killed by signal 9], [could not be started: no such file]. *)

val failure_line : failure -> string
(** Pure. One line for a person: what was attempted, how it ended, and what the command said. *)

val read_file : string -> string
(** The whole contents of a file, read as bytes.
    @raise Sys_error when it cannot be opened or read. *)

val write_file : string -> string -> unit
(** Writes to a temporary file beside the target and renames it, so a reader never sees half a file.
    @raise Sys_error when it cannot be written. *)

val mkdir_p : string -> unit
(** Makes a folder and every folder above it that is missing. A folder that is already there is left alone.
    @raise Unix.Unix_error when a folder cannot be made. *)
