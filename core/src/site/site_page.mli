(** The page of the site as it is kept in [core/site], compiled in as strings by a dune rule. *)

val shell : string
(** [index.html]. It names its stylesheet and its scripts as files. *)

val parts : (string * string) list
(** Each file the shell names except the data, as its name and its text. *)
