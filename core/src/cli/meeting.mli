(** Whether two changes made side by side from one base meet: one module, an arrow between theirs either way, or an
    import in a Python file one side changed, read by the Python pack, into a module the other side changed. *)

val met : Project.t -> prefix:string -> base:string -> mine:string -> trunk:string -> string list
