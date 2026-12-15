(** What a command of the tool itself writes into the shared folder: a finished file, never read as an edit in place. *)

val put : Project.t -> (string * string) list -> unit
(** [put p files]: each path, from the project's folder, with its text, landed in one step under [landing.lock] and
    noted in [.git/p8/written.json]; a card that has one open gets the same text in its scratch space. It stops
    before anything is written when a card has one of them open with an edit it never put. *)
