(** [p8b follow]: bring the workspace in step with main on origin. Local commits origin lacks are replayed on top in
    Git alone, each in the form an agent resolved it in where it disagrees with the trunk ({!Resolving}); the replayed
    head is verified before the trunk moves, and every file that changes lands in the shared folder in one step
    ({!Landing}), never over a file a card has open or one with uncommitted work. Main as it was is kept under
    [refs/p8/kept]. It holds [commit.lock] as a commit does, so the commit that was verified is the one that stays. *)

val main : string list -> int
(** [p8b follow [--agent A] [--tool DIR]]: [DIR] is the folder of the tool whose verifier judges a replay. 0 when
    main is in step, 1 when nothing was moved, with why on the error stream; 2 for a project that is not one. *)
