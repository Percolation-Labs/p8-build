(** The caps on the board [PHIL-26]: no card is cut while the board has 20 open cards nobody holds, the founding cards
    apart, or [flow.max_open_needs] needs nobody took. A refusal names the batch to deal with first: the steps of the
    module with the most open, oldest first, at most five of them. *)

val refuse_at_cap : Taking.ask -> unit
(** Stop a cut while the board is at a cap, before anything is drawn. Only a refusal is worth asking origin about:
    what another machine answered since may have made room. *)
