(** [p8b park]: a card nobody works on goes off the board onto the roadmap; one in hand stays. With [--open] a card in
    hand is handed back to the board, open with no holder: by its holder at any time, by anyone once the holder is
    past a step it declared and has given no sign for [flow.card_minutes]. The next agent to claim it is told who
    handed it back, why, and the step its holder last flashed. *)

val usage : string * string

val main : string list -> int
(** 0 done, 1 refused, 2 for words it cannot read. *)
