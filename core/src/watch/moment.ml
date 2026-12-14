type t = {
  project : Project.t; now : float; at : string option; changed : (string * string) list;
  cards : Card_types.card list; events : Git.event list; flashes : Flash_types.flash list; worked : (string * float) list;
}

let ( let* ) = Result.bind

let all f items =
  let add item rest = let* rest = rest in Result.map (fun x -> x :: rest) (f item) in
  List.fold_right add items (Ok [])

(* The blobs of the JSON files directly in one folder: those the commit holds, and on top those it does not carry yet. *)
let blobs (p : Project.t) at changed ~folder =
  let* held = match at with None -> Ok [] | Some at -> Board_git.folder_at p.repo at folder in
  let blob (e : Board_tree.entry) = match e.kind with Board_tree.Blob _ -> Some (e.name, e.hash) | Board_tree.Tree -> None in
  let put held (path, blob) = if Filename.dirname path <> folder then held else (Filename.basename path, blob) :: List.remove_assoc (Filename.basename path) held in
  Ok (List.filter (fun (name, _) -> Filename.check_suffix name ".json") (List.fold_left put (List.filter_map blob held) changed))

let in_folder (p : Project.t) at changed folder read =
  let folder = p.schematic.name ^ "/" ^ folder in
  let one (name, blob) = Result.map_error (fun e -> Printf.sprintf "%s/%s: %s" folder name e) (Result.bind (Result.bind (Board_git.cat p.repo blob) Jx.parse) read) in
  let* found = blobs p at changed ~folder in
  all one (List.sort compare found)

let files m ~folder = in_folder m.project m.at m.changed folder Result.ok

let read (p : Project.t) ~at ~changed ~event ~worked =
  let* now = Clock.now () in
  let* cards = in_folder p at changed "cards" Card_types.card_of_json in
  let* held = match at with None -> Ok [] | Some at -> Git.events_at p.repo ~project:p.schematic.name at in
  let* added = all Git.parse_event (Option.to_list event) in
  let in_hand = List.exists (fun (c : Card_types.card) -> c.status = Doing && c.owner <> None) cards in
  let* flashes = if in_hand then Board.latest_flashes p.repo ~project:p.schematic.name else Ok [] in
  Ok { project = p; now; at; changed; cards; events = held @ added; flashes; worked }
