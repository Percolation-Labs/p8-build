type message = { author : string; body : Event_types.event_body; say : string }
type file = { path : string; contents : string }

type follower = {
  path : string;
  write : parent:string option -> files:(string * string) list -> event:string -> (string, string) result;
}

module Agents = Map.Make (String)

let ( let* ) = Result.bind
let card_path ~(project : string) (card : string) : string = Printf.sprintf "%s/cards/%s.json" project card

(* tools/p8lib/record stamps an event with round(time.time(), 3). *)
let stamp (now : float) : float = Float.round (now *. 1000.) /. 1000.

let event_line ~(project : string) ~(now : float) (m : message) : string =
  Board_json.line (Event_types.event_to_json { t = stamp now; project; body = m.body })

(* The subject is one line whatever the words hold, as Git wants it. The words stand whole in the event. *)
let body ~(project : string) (m : message) (line : string) : string =
  Printf.sprintf "%s: %s\n\n%s\n" project (String.map (function '\n' | '\r' -> ' ' | c -> c) m.say) line
let text ~(project : string) ~(now : float) (m : message) : string = body ~project m (event_line ~project ~now m)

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

let given (dir : string) ~(edits : Board_tree.edit list) ~(unchanged : (string * string option) list) ~(follow : follower list)
    ~(ident : string) ~(event : string) (message : string) : (bool, string) result =
  let guard tip =
    List.fold_left (fun acc (path, blob) -> let* ok = acc in if not ok then Ok false else Result.map (( = ) blob) (Board_git.blob_at dir tip path)) (Ok true) unchanged
  in
  attempt dir ~guard ~follow ~edits ~ident ~event message 200

let write ?(removed : string list = []) (dir : string) ~(files : file list) ~(guard : asked) ~(follow : follower list) ~(project : string)
    (m : message) : (bool, string) result =
  let* now = Clock.now () in
  let* puts = put dir files in
  let edits = puts @ List.map (fun path -> { Board_tree.path; change = Board_tree.Remove }) removed in
  let event = event_line ~project ~now m in
  attempt dir ~guard ~follow ~edits ~ident:(Board_obj.ident m.author now) ~event (body ~project m event) 200

let record ?(files : file list = []) ?(guard : string option -> bool = fun _ -> true) ?(follow : follower list = []) (dir : string)
    ~(project : string) (m : message) : (bool, string) result =
  write dir ~files ~guard:(fun tip -> Ok (guard tip)) ~follow ~project m

(* A blob of the board read into a global type, or what is wrong with it. *)
let typed_at (dir : string) (read : Jx.t -> ('a, string) result) (hash : string) : ('a, string) result =
  let* text = Board_git.cat dir hash in
  let* json = Result.map_error (fun e -> Printf.sprintf "the board blob %s is not JSON: %s" hash e) (Jx.parse text) in
  Result.map_error (fun e -> Printf.sprintf "the board blob %s is not of its type: %s" hash e) (read json)

let read_card (dir : string) ~(project : string) (card : string) : ((string * Card_types.card) option, string) result =
  let* tip = Board_git.tip dir Board_git.board in
  let* found = Board_git.blob_at dir tip (card_path ~project card) in
  match found with
  | None -> Ok None
  | Some hash -> Result.map (fun c -> Some (hash, c)) (typed_at dir Card_types.card_of_json hash)

(* The compare-and-swap of a claim: the guard holds only while the card is the blob it was read from. *)
type lease = Taken of file | Freed of string

let write_card ?(guard : string option -> bool = fun _ -> true) ?(follow : follower list = []) ?(leases : lease list = []) (dir : string)
    ~(project : string) ~(blob : string option) (card : Card_types.card) (m : message) : (bool, string) result =
  let path = card_path ~project card.id in
  let unchanged tip = Result.map (fun now -> now = blob && guard tip) (Board_git.blob_at dir tip path) in
  let taken = List.filter_map (function Taken f -> Some f | Freed _ -> None) leases in
  let removed = List.filter_map (function Freed p -> Some p | Taken _ -> None) leases in
  let files = { path; contents = Board_json.pretty (Card_types.card_to_json card) ^ "\n" } :: taken in
  write ~removed dir ~files ~guard:unchanged ~follow ~project m

(* A file of a board commit that lies directly in one folder and ends in .json: its name less the suffix, and its blob. *)
type found = { stem : string; blob : string }

let json_files (dir : string) (commit : string option) ~(folder : string) : (found list, string) result =
  let* entries = match commit with None -> Ok [] | Some c -> Board_git.folder_at dir c folder in
  let named (e : Board_tree.entry) =
    match e.kind with
    | Board_tree.Blob _ when Filename.check_suffix e.name ".json" -> Some { stem = Filename.chop_suffix e.name ".json"; blob = e.hash }
    | Board_tree.Blob _ | Board_tree.Tree -> None
  in
  Ok (List.filter_map named entries)

(* A card that is not a Card is named by its file, which is its id, so nobody has to find it by its blob. *)
let cards_at (dir : string) ~(project : string) (tip : string option) : (Card_types.card list, string) result =
  let* found = json_files dir tip ~folder:(project ^ "/cards") in
  let card f = Result.map_error (fun e -> Printf.sprintf "the card %s: %s" f.stem e) (typed_at dir Card_types.card_of_json f.blob) in
  each card found

let cards (dir : string) ~(project : string) : (Card_types.card list, string) result =
  let* tip = Board_git.tip dir Board_git.board in
  cards_at dir ~project tip

let newest (by : Flash_types.flash Agents.t) (f : Flash_types.flash) : Flash_types.flash Agents.t =
  Agents.update f.agent (function Some (had : Flash_types.flash) when had.t >= f.t -> Some had | _ -> Some f) by

let flashes_at (dir : string) ~(project : string) (ref : string) : (Flash_types.flash list, string) result =
  let* tip = Board_git.tip dir ref in
  let* found = json_files dir tip ~folder:project in
  each (fun f -> typed_at dir Flash_types.flash_of_json f.blob) found

let latest_flashes (dir : string) ~(project : string) : (Flash_types.flash list, string) result =
  let* theirs = flashes_at dir ~project Board_git.signal_remote in
  let* mine = flashes_at dir ~project Board_git.signal in
  Ok (List.map snd (Agents.bindings (List.fold_left newest Agents.empty (theirs @ mine))))

let sync : ?tool:string -> string -> (string list, string) result = Board_sync.sync
