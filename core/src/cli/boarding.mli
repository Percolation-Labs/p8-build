(** [p8 init] inside a project: the board in step with the schematic, and the push guard. *)

val board : Project.t -> entry:string -> unit
(** Open a card on the board for each card of the schematic the board lacks, and give each the module, the surface
    and the contracts the schematic draws; then bring the board in step with origin and install the hook that refuses
    a push to main while pull requests are required, calling the tool at [entry]. *)
