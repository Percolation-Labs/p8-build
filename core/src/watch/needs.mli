(** Needs on the record: who asked for which file and why, who took each, which were answered or closed, and which
    wait for nobody any more: the one rule of each. [p8 needs], [p8 status], the fault lines, the cap on open needs and
    the commands that take and close a need all ask here, through [p8b waits --needs]. *)

type t = {
  id : string;  (** its short name, [n-] and six digits, worked out from when it was asked and by whom *)
  key : string;  (** what the board's file of takes knows it by: the time as Python writes it, a bar, the agent *)
  agent : string;  (** who asked *)
  path : string option;
  why : string;
  t : float;
  taken_by : string option;
  card : string option;  (** the card it was taken onto *)
  answered_in : string option;  (** the commit that answered it *)
  verdict : string option;  (** what the line that answered it says: [taken in], [refused], or [unsaid] where it says neither; [closed] for one closed by hand *)
  closed_by : string option;
  reason : string option;  (** why it was closed, when no commit answered it *)
  over : string option;
      (** why nobody waits for it although nobody answered it: who asked leased the file since, or every card that
          agent had in hand when it asked is done or parked. It stays on the record and is no fault. *)
}

val settled : t -> bool
(** Pure. Answered by a commit, or closed. *)

val waited_on : t -> bool
(** Pure. Neither {!settled} nor over: somebody still waits for it. *)

val unclaimed : t -> bool
(** Pure. {!waited_on}, and nobody took it. *)

val state : t -> string
(** Pure. Where it stands, in a few words. *)

type answer = { commit : string; author : string; at : float; card : string; agent : string; need : string option; text : string }
(** One [Answers: <agent> (<need>): <text>] line of a commit on the trunk. [need] is none on a line that names none. *)

val answers_of : commit:string -> author:string -> at:float -> card:string -> string -> answer list
(** Pure. The Answers lines of one commit's message, in order. *)

val judged : events:Git.event list -> cards:Card_types.card list -> takes:Jx.t list -> answer list -> t list
(** Pure. Every need of these events, the oldest first. [takes] is the board's files of takes. A line that names a need
    answers that one and no other; a line that names none answers the oldest need it reaches that no other line has:
    one taken before it was written, asked by the agent it names, and on the card of the commit, or, for a need on no
    card, taken by the commit's author. A line older than the need answers nothing. *)

val read : Moment.t -> (t list, string) result
(** {!judged} of one board commit and the trunk of this clone. The history is read only when a need that was taken has
    not been closed. *)

val to_json : t -> Jx.t
(** One row for the tool: every field, and [state] and the three judgements by their names. *)
