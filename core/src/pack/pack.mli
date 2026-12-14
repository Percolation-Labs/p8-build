(** A language pack is an external command. The core sends one JSON request on its standard input and reads
    one JSON response from its standard output. See PROTOCOL.md. The core knows nothing else about a language. *)

type t = { name : string; command : string list; extensions : string list; dir : string }

val of_manifest : dir:string -> string -> (t, string) result
(** Pure. Reads a [pack.json]. [{pack}] in the command stands for the pack's own folder. *)

val packs_dir : unit -> string option
(** [$P8_PACKS] if set, else the nearest [packs] folder at or above the folder of this executable. *)

val installed : string -> t list

val choose : ?name:string -> t list -> source_dir:string -> (t, string) result
(** The pack with the given name. With no name, the first pack one of whose extensions occurs under [source_dir]. *)

val request : ?files:string list -> verb:string -> root:string -> repo:string -> Schematic.t -> Schematic.config -> Jx.t
(** Pure. The request body sent for every verb, with the files the pack is to read when the verb is about files. *)

val call : t -> verb:string -> Jx.t -> (Jx.t, string) result
(** Run the pack for one verb. An exit code other than 0, output that is not JSON, or a response with an
    [error] field is an Error. *)
