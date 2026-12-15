(** The way through a local commit that the trunk disagrees with: a follow lays it out in [.git/p8/resolve/<12>], a
    checkout of its own on the trunk with both versions between conflict marks; what an agent leaves there lands as
    the commit, under the author, time and message it had. Nothing else moves meanwhile. Also the Git a follow runs:
    [git] stops the follow on a Git that failed, [run] answers it. *)

exception Stop of string
(** A follow ends here, having moved nothing, with these words. *)

val run : ?stdin:string -> ?env:string list -> string -> string list -> (string, string) result
val git : ?stdin:string -> ?env:string list -> string -> string list -> string
val line : ?env:string list -> string -> string list -> string
val lines : string -> string list
val short : int -> string -> string
val sprintf : ('a, unit, string) format -> 'a

val has : string -> string -> bool
(** [has sub s]: whether [sub] is in [s]. *)

val commit_tree : string -> tree:string -> parent:string -> string -> string
(** [commit_tree top ~tree ~parent c]: a commit of [tree] on [parent] with the author, time and message of [c]. *)

val kept : Project.t -> string -> string
(** Keep a commit under [refs/p8/kept/<12>], which no p8 removes, and answer the ref. *)

val disputed : Project.t -> string -> onto:string -> tree:string -> string list -> agent:string option -> now:float -> string
(** The resolution of a commit that disagrees with the trunk, once its agent finished one; otherwise it lays the commit
    out, or names what is left in the space that stands, and stops. *)

val form_of : Project.t -> string -> agent:string option -> string
(** The form a commit is replayed in: its resolution when it has one, remade when its agent changed it since. *)

val cleared : Project.t -> unit
(** Give up every space once main has followed; one still open is kept first under [refs/p8/kept], and that is said. *)
