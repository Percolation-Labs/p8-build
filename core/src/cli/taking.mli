(** What a commit takes, from one look at the folder: the changed files of the card's box no other card leases, once
    none lies in no module or in one nobody holds, each was put or written by the tool, and the check says nothing. *)

type ask = { p : Project.t; prefix : string; card : string; agent : string; message : string; clauses : string; verify : bool;
             cheap : bool; leave : bool; tool : string; entry : string; worked : (string * float) list }

exception Refused of int
(** The command ends with this status, having said why on the output stream. *)

val printf : ('a, out_channel, unit) format -> 'a
val record : ask -> Event_types.event_body -> string -> unit
val taken : ask -> Card_types.card -> string list
