type message = { kind : string; agent : string option; card : string option; fields : (string * Jx.t) list; say : string }
type file = { path : string; contents : string }

type follower = {
  path : string;
  write : parent:string option -> files:(string * string) list -> event:string -> (string, string) result;
}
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

let body ~(project : string) (m : message) (line : string) : string = Printf.sprintf "%s: %s\n\n%s\n" project m.say line

(* Each of a list through [f], or the first error. *)
let each (f : 'a -> ('b, string) result) (xs : 'a list) : ('b list, string) result =
  let step acc x = Result.bind acc (fun got -> Result.map (fun y -> y :: got) (f x)) in
  Result.map List.rev (List.fold_left step (Ok []) xs)

(* The files that follow the board, as the event leaves them over [parent]: written in the event's own commit. *)
let followed (dir : string) (follow : follower list) ~(parent : string option) ~(edits : Board_tree.edit list) (event : string) :
    (Board_tree.edit list, string) result =
  let put (e : Board_tree.edit) = match e.change with Board_tree.Put hash -> Some (e.path, hash) | Board_tree.Remove -> None in
  let files = List.filter_map put edits in
  let one (f : follower) =
    let* text = f.write ~parent ~files ~event in
    let* hash = Board_git.write_blob dir text in
    Ok { Board_tree.path = f.path; change = Board_tree.Put hash }
  in
  each one follow

let put (dir : string) (files : file list) : (Board_tree.edit list, string) result =
  let add acc (f : file) =
    let* done_ = acc in
    let* hash = Board_git.write_blob dir f.contents in
    Ok ({ Board_tree.path = f.path; change = Board_tree.Put hash } :: done_)
  in
  Result.map List.rev (List.fold_left add (Ok []) files)

(* A guard as the writer asks it: whether to write over a tip, or what could not be read to tell. *)
type asked = string option -> (bool, string) result

(* Write over the tip the guard accepts; on a lost race, start again from the new tip and ask the guard again. *)
let rec attempt (dir : string) ~(guard : asked) ~(follow : follower list) ~(edits : Board_tree.edit list) ~(ident : string)
    ~(event : string) (message : string) (tries : int) : (bool, string) result =
  if tries = 0 then Error "the board kept changing: 200 writes in a row lost the race to move p8-board"
  else
    let* parent = Board_git.tip dir Board_git.board in
    let* accepted = guard parent in
    if not accepted then Ok false
    else
      let* kept = followed dir follow ~parent ~edits event in
      let* made = Board_obj.commit dir ~parent ~edits:(edits @ kept) ~ident message in
      let* swapped = Board_git.swap dir Board_git.board ~next:made ~was:parent in
      match swapped with
      | Board_git.Swapped -> Ok true
      | Board_git.Lost -> Unix.sleepf 0.01; attempt dir ~guard ~follow ~edits ~ident ~event message (tries - 1)

let write (dir : string) ~(files : file list) ~(guard : asked) ~(follow : follower list) ~(project : string) (m : message) :
    (bool, string) result =
  let now = Unix.gettimeofday () in
  let* edits = put dir files in
  let event = Board_json.line (event ~project now m) in
  attempt dir ~guard ~follow ~edits ~ident:(Board_obj.ident (Option.value m.agent ~default:"p8") now) ~event (body ~project m event) 200

let record ?(files : file list = []) ?(guard : string option -> bool = fun _ -> true) ?(follow : follower list = []) (dir : string)
    ~(project : string) (m : message) : (bool, string) result =
  write dir ~files ~guard:(fun tip -> Ok (guard tip)) ~follow ~project m

let json_at (dir : string) (hash : string) : (Jx.t, string) result =
  let* text = Board_git.cat dir hash in
  Result.map_error (fun e -> Printf.sprintf "the board blob %s is not JSON: %s" hash e) (Jx.parse text)

let card_at (dir : string) ~(project : string) (card : string) : ((string * Jx.t) option, string) result =
  let* tip = Board_git.tip dir Board_git.board in
  let* found = Board_git.blob_at dir tip (card_path ~project card) in
  match found with None -> Ok None | Some hash -> Result.map (fun j -> Some (hash, j)) (json_at dir hash)

(* The one place a board that cannot be read reads as no card, because core/src/cli takes an option (need n-bfca4b). *)
let read_card (dir : string) ~(project : string) (card : string) : ((string * Jx.t) option, string) result =
  card_at dir ~project card

(* The compare-and-swap of a claim: the guard holds only while the card is the blob it was read from. *)
let write_card ?(guard : string option -> bool = fun _ -> true) ?(follow : follower list = []) (dir : string) ~(project : string) ~(card : string)
    ~(blob : string option) (data : Jx.t) (m : message) : (bool, string) result =
  let path = card_path ~project card in
  let unchanged tip = Result.map (fun now -> now = blob && guard tip) (Board_git.blob_at dir tip path) in
  let files = [ { path; contents = Board_json.pretty data ^ "\n" } ] in
  write dir ~files ~guard:unchanged ~follow ~project { m with card = Some card }

(* A file of a board commit that lies directly in one folder and ends in .json: its name less the suffix, and its blob. *)
type found = { stem : string; blob : string }

let json_files (dir : string) (commit : string option) ~(folder : string) : (found list, string) result =
  let* files = match commit with None -> Ok [] | Some c -> Board_git.files_at dir c in
  let named (e : Board_tree.entry) =
    if Filename.dirname e.name = folder && Filename.check_suffix e.name ".json" then
      Some { stem = Filename.chop_suffix (Filename.basename e.name) ".json"; blob = e.hash }
    else None
  in
  Ok (List.filter_map named files)

let cards_at (dir : string) ~(project : string) (tip : string option) : (Jx.t list, string) result =
  let* found = json_files dir tip ~folder:(project ^ "/cards") in
  each (fun f -> json_at dir f.blob) found

(* A flash as tools/p8lib/heliograph writes it, parsed once, the agent named by its file. One that lacks a field the
   writer always writes is no flash. *)
let flash_of (agent : string) (j : Jx.t) : flash option =
  let ( let* ) = Option.bind in
  let* card = Jx.str_opt j "card" in
  let* t = Jx.float_opt j "t" in
  let* step = Jx.int_opt j "step" in
  let* of_ = Jx.int_opt j "of" in
  let* note = Jx.str_opt j "note" in
  Some { agent; card; t; step; of_; note }

let newest (by : flash Agents.t) (f : flash) : flash Agents.t =
  Agents.update f.agent (function Some had when had.t >= f.t -> Some had | _ -> Some f) by

let flashes_at (dir : string) ~(project : string) (ref : string) : (flash list, string) result =
  let* tip = Board_git.tip dir ref in
  let* found = json_files dir tip ~folder:project in
  let* read = each (fun f -> Result.map (fun j -> flash_of f.stem j) (json_at dir f.blob)) found in
  Ok (List.filter_map Fun.id read)

let latest_flashes (dir : string) ~(project : string) : (flash list, string) result =
  let* theirs = flashes_at dir ~project Board_git.signal_remote in
  let* mine = flashes_at dir ~project Board_git.signal in
  Ok (List.map snd (Agents.bindings (List.fold_left newest Agents.empty (theirs @ mine))))

let flash_json (f : flash) : Jx.t =
  `Assoc [ ("agent", `String f.agent); ("card", `String f.card); ("note", `String f.note); ("of", `Int f.of_); ("step", `Int f.step); ("t", `Float f.t) ]

let flashes (dir : string) ~(project : string) : (Jx.t list, string) result =
  Result.map (List.map flash_json) (latest_flashes dir ~project)
let sync : string -> (string list, string) result = Board_sync.sync
