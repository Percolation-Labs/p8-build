(** The landing: a set of finished files arrives in the shared folder in one step, each whole or none at all. Every
    file is first written whole beside its place, then each takes its place by a rename, so no reader sees half a
    file; if any step fails, every file goes back as it was. The tool's put, open --close, init and cut land through
    [p8b land], and p8b's own commands through {!land_all}. *)

type arrival = { path : string;  (** from the project's folder *) blob : string option;  (** what it will hold, none when it leaves *) mode : int }

val holding : ?shared:bool -> ?say:string * string -> Project.t -> string -> (unit -> 'a) -> 'a
(** [holding p name f] runs [f] holding [.git/p8/<name>], [landing.lock] or [commit.lock]: a POSIX record lock, the
    kind the tool takes with fcntl.lockf, so p8b and the tool wait for each other. [shared] for a reader of whole sets.
    With [say] (what, who), as the trunk is held, it first says what it waits for, and then writes [the what of who]. *)

val land_all : Project.t -> arrival list -> (unit, string) result
(** Land the files in the project's folder, the caller holding [landing.lock]. An error says nothing was put and why. *)

val main : string list -> int
(** [p8b land [--held]]: the arrivals on standard input, one [path<TAB>blob|-<TAB>mode] a line (the mode in octal),
    under [landing.lock] unless the caller holds it. 0 when they landed, 1 when nothing was put. *)
