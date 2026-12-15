(** [p8b cut]: one step draws a card in the schematic, commits that one change with the subject [card: <title>] and
    opens the card on the board. The commit is made from the schematic of the last commit while the trunk is held
    still, so it carries the cut and nothing more, and the cards that are done leave the drawing in it, all but the
    founding cards. The shared file and every card's unedited copy of it get the same change through the landing. It
    refuses a module that is not drawn, a card that exists, a card to follow that does not, a board at a cap
    ({!Capping}), and a card the last commit draws already [CUT-10]: then nothing moves. *)

val usage : string * string

val main : string list -> int
(** 0 cut, 1 refused, 2 for words it cannot read. *)

val draw_main : string list -> int
(** [p8b draw]: the drawing and its commit alone, for a card the board opened by itself, as [p8 needs --take] does. *)
