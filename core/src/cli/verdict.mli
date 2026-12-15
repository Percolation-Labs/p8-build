(** The verdict of the tool's verifier on one commit, asked of the tool until the core verifies on its own. *)

type t = { failure : string option; detail : string; secs : float; summary : string }
val verified : tool:string -> root:string -> ?agent:string -> ?card:string -> ?tier:string -> ?since:string -> string -> t
