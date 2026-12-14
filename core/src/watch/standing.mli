(** One card in hand with its holder, and one card just closed with who closed it: what the record says of each. Which
    one state its agent is in is for {!Roster} to say. Pure, over what a {!Moment} holds. *)

type state =
  | Working
  | Blocked  (** the last heard from the holder was asking for what it still waits on, or it waits on something and fell silent *)
  | Silent  (** nothing heard from it within [flow.card_minutes], and it named nothing it waits on *)

type spent = {
  staffed : float option;  (** the minutes from the card being opened to its claim *)
  machine : float;  (** the minutes its runs took, and its commits waited for another agent's lock *)
  worked : float;  (** the rest of the time it was in hand *)
}

type hand = {
  holder : string;
  card : Card_types.card;
  state : state;
  reason : string option;  (** the newest thing the holder asked for and still waits on *)
  claimed : float option;
  flash : Flash_types.flash option;  (** the holder's latest, when it is about this card *)
  words : string option;  (** the last the holder itself said of the card *)
  quiet : float option;  (** the minutes since it was last heard from, none when it never was *)
  in_hand : float option;  (** the minutes since it took the card *)
  spent : spent;
}

type closed = { by : string; closed : string; ago : float; took : float option; spent : spent }
(** A card its agent closed [ago] minutes before now, after [took] minutes in hand. *)

val tenth : float -> float
(** Minutes as they are printed and kept: to one decimal. *)

val limit : Moment.t -> int
(** [flow.card_minutes]. *)

val in_hand : Moment.t -> Needs.t list -> hand list
(** Every card in someone's hands, by card. *)

val closed : Moment.t -> by:string -> Git.event -> closed
(** The card this [done] closed, under the name its agent has now. *)

val no_sign : Moment.t -> hand list -> string list
(** One fault line for each card in hand whose holder is {!Silent}. *)
