type message = { kind : string; agent : string option; card : string option; fields : (string * Jx.t) list; say : string }
type flash = { agent : string; card : string; t : float; step : int; of_ : int; note : string }

module Agents = Map.Make (String)

let ( let* ) = Result.bind
let card_path ~(project : string) (card : string) : string = Printf.sprintf "%s/cards/%s.json" project card

(* tools/p8lib/record stamps an event with round(time.time(), 3). *)
let stamp (now : float) : float = Float.round (now *. 1000.) /. 1000.

(* The event as tools/p8lib/record keeps it: its own fields over t, kind, project, agent and card. *)
let event ~(project : string) (now : float) (m : message) : Jx.t =
  let named k = Option.map (fun v -> (k, `String v)) in
  let base = [ ("t", `Float (stamp now)); ("kind", `String m.kind); ("project", `String project) ] in
  let all = base @ List.filter_map Fun.id [ named "agent" m.agent; named "card" m.card ] @ m.fields in
  `Assoc (List.fold_left (fun acc (k, v) -> (k, v) :: List.remove_assoc k acc) [] all)

let body ~(project : string) (now : float) (m : message) : string =
  Printf.sprintf "%s: %s\n\n%s\n" project m.say (Board_json.line (event ~project now m))

let put (dir : string) (files : (string * string) list) : (Board_tree.edit list, string) result =
  let add acc (path, contents) =
    let* done_ = acc in
    let* hash = Board_git.write_blob dir contents in
    Ok ({ Board_tree.path; change = Board_tree.Put hash } :: done_)
  in
  Result.map List.rev (List.fold_left add (Ok []) files)

(* Write over the tip the guard accepts; on a lost race, start again from the new tip and ask the guard again. *)
let rec attempt (dir : string) ~(guard : string option -> bool) ~(edits : Board_tree.edit list) ~(ident : string)
    (message : string) (tries : int) : (bool, string) result =
  let parent = Board_git.tip dir Board_git.board in
  if tries = 0 then Error "the board kept changing: 200 writes in a row lost the race to move p8-board"
  else if not (guard parent) then Ok false
  else
    let* made = Board_obj.commit dir ~parent ~edits ~ident message in
    match Board_git.swap dir Board_git.board ~next:made ~was:parent with
    | Board_git.Swapped -> Ok true
    | Board_git.Lost -> Unix.sleepf 0.01; attempt dir ~guard ~edits ~ident message (tries - 1)

let record ?(files : (string * string) list = []) ?(guard : string option -> bool = fun _ -> true) (dir : string)
    ~(project : string) (m : message) : (bool, string) result =
  let now = Unix.gettimeofday () in
  let* edits = put dir files in
  attempt dir ~guard ~edits ~ident:(Board_obj.ident (Option.value m.agent ~default:"p8") now) (body ~project now m) 200

let json_at (dir : string) (hash : string) : Jx.t option = Option.bind (Board_git.cat dir hash) (fun text -> Result.to_option (Jx.parse text))

let read_card (dir : string) ~(project : string) (card : string) : (string * Jx.t) option =
  let tip = Board_git.tip dir Board_git.board in
  Option.bind (Board_git.blob_at dir tip (card_path ~project card)) (fun hash -> Option.map (fun j -> (hash, j)) (json_at dir hash))

(* The compare-and-swap of a claim: the guard holds only while the card is the blob it was read from. *)
let write_card ?(guard : string option -> bool = fun _ -> true) (dir : string) ~(project : string) ~(card : string)
    ~(blob : string option) (data : Jx.t) (m : message) : (bool, string) result =
  let path = card_path ~project card in
  let unchanged tip = Board_git.blob_at dir tip path = blob && guard tip in
  record ~files:[ (path, Board_json.pretty data ^ "\n") ] ~guard:unchanged dir ~project { m with card = Some card }

(* A file of a board commit that lies directly in one folder and ends in .json: its name less the suffix, and its blob. *)
type found = { stem : string; blob : string }

let json_files (dir : string) (commit : string option) ~(folder : string) : found list =
  (* A listing that fails reads as no files: what is read here is a signal, worth nothing once stale, and a write
     is never made from it. *)
  let files = Option.fold commit ~none:[] ~some:(fun c -> Result.value (Board_git.files_at dir c) ~default:[]) in
  let named (e : Board_tree.entry) =
    if Filename.dirname e.name = folder && Filename.check_suffix e.name ".json" then
      Some { stem = Filename.chop_suffix (Filename.basename e.name) ".json"; blob = e.hash }
    else None
  in
  List.filter_map named files

let cards_at (dir : string) ~(project : string) (tip : string option) : Jx.t list =
  List.filter_map (fun f -> json_at dir f.blob) (json_files dir tip ~folder:(project ^ "/cards"))

(* A flash as tools/p8lib/heliograph writes it, parsed once, the agent named by its file. One that lacks a field the
   writer always writes is no flash. *)
let flash_of (dir : string) (f : found) : flash option =
  let ( let* ) = Option.bind in
  let* j = json_at dir f.blob in
  let* card = Jx.str_opt j "card" in
  let* t = Jx.float_opt j "t" in
  let* step = Jx.int_opt j "step" in
  let* of_ = Jx.int_opt j "of" in
  let* note = Jx.str_opt j "note" in
  Some { agent = f.stem; card; t; step; of_; note }

let newest (by : flash Agents.t) (f : flash) : flash Agents.t =
  Agents.update f.agent (function Some had when had.t >= f.t -> Some had | _ -> Some f) by

let latest_flashes (dir : string) ~(project : string) : flash list =
  let at ref = List.filter_map (flash_of dir) (json_files dir (Board_git.tip dir ref) ~folder:project) in
  let all = at Board_git.signal_remote @ at Board_git.signal in
  List.map snd (Agents.bindings (List.fold_left newest Agents.empty all))

let flash_json (f : flash) : Jx.t =
  `Assoc [ ("agent", `String f.agent); ("card", `String f.card); ("note", `String f.note); ("of", `Int f.of_); ("step", `Int f.step); ("t", `Float f.t) ]

let flashes (dir : string) ~(project : string) : Jx.t list = List.map flash_json (latest_flashes dir ~project)
let sync : string -> (string list, string) result = Board_sync.sync
