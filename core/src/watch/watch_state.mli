(** The state file a receipt carries. Every board commit carries [<project>/state.json] as {!State} writes it for that commit, and a receipt of {!Watch} is a board commit like any other: its tree
    is the board's as it is, with the state file rewritten for the receipt's event. *)

val entries : string -> name:string -> line:string -> string
(** Pure. [entries listing ~name ~line]: what [git ls-tree] listed, as [git mktree] reads it, with the entry called
    [name] taken out and [line] put in its place. *)

val tree : Project.t -> at:string -> event:string -> (string, string) result
(** [tree p ~at ~event]: the tree of a receipt on the board commit [at] whose event is the one line [event]: the tree of
    [at] with [<project>/state.json] as {!State} writes it for that event. An error says which step failed and what
    came back. *)
