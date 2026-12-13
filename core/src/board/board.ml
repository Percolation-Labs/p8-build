type message = { kind : string; agent : string option; card : string option; fields : (string * Jx.t) list; say : string }

let ( let* ) = Result.bind
let card_path ~project card = Printf.sprintf "%s/cards/%s.json" project card

(* tools/p8lib/record stamps an event with round(time.time(), 3). *)
let stamp now = Float.round (now *. 1000.) /. 1000.

(* The event as tools/p8lib/record keeps it: its own fields over t, kind, project, agent and card. *)
let event ~project now m : Jx.t =
  let named k = Option.map (fun v -> (k, `String v)) in
  let base = [ ("t", `Float (stamp now)); ("kind", `String m.kind); ("project", `String project) ] in
  let all = base @ List.filter_map Fun.id [ named "agent" m.agent; named "card" m.card ] @ m.fields in
  `Assoc (List.fold_left (fun acc (k, v) -> (k, v) :: List.remove_assoc k acc) [] all)

let body ~project now m = Printf.sprintf "%s: %s\n\n%s\n" project m.say (Board_json.line (event ~project now m))

let blobs dir files =
  List.fold_left
    (fun acc (path, contents) ->
      let* done_ = acc in
      let* sha = Board_obj.write_blob dir contents in
      Ok ((path, sha) :: done_))
    (Ok []) files

let record ?(files = []) ?(guard = fun _ -> true) dir ~project m =
  let now = Unix.gettimeofday () in
  let message = body ~project now m in
  let ident = Board_obj.ident (Option.value m.agent ~default:"p8") now in
  let* files = blobs dir files in
  let rec go tries =
    let parent = Board_obj.tip dir Board_obj.board in
    if tries = 0 then Error "the board kept changing, gave up"
    else if not (guard parent) then Ok false
    else
      let* made = Board_obj.commit dir ~parent ~files:(List.rev files) ~ident message in
      if Board_obj.swap dir Board_obj.board made parent then Ok true else (Unix.sleepf 0.01; go (tries - 1))
  in
  go 200

let json_of dir sha = Option.bind (Board_obj.cat dir sha) (fun text -> Result.to_option (Jx.parse text))

let read_card dir ~project card =
  let tip = Board_obj.tip dir Board_obj.board in
  Option.bind (Board_obj.blob_at dir tip (card_path ~project card)) (fun sha ->
      Option.map (fun j -> (sha, j)) (json_of dir sha))

(* The compare-and-swap of a claim: the guard holds only while the card is the blob it was read from. *)
let write_card ?(guard = fun _ -> true) dir ~project ~card ~blob data m =
  let path = card_path ~project card in
  let unchanged tip = Board_obj.blob_at dir tip path = blob && guard tip in
  record ~files:[ (path, Board_json.pretty data ^ "\n") ] ~guard:unchanged dir ~project { m with card = Some card }

let cards_at dir ~project tip =
  let listed = Option.fold tip ~none:"" ~some:(fun c -> (Git.git dir [ "ls-tree"; "--full-tree"; "--name-only"; c; project ^ "/cards/" ]).out) in
  let card path = if Filename.check_suffix path ".json" then Option.bind (Board_obj.blob_at dir tip path) (json_of dir) else None in
  List.filter_map card (String.split_on_char '\n' listed)

(* Each flash of a commit of p8-now, "<project>/<agent>.json", as (agent, flash). *)
let flashes_at dir ~project commit =
  let listed = Option.fold commit ~none:"" ~some:(fun c -> (Git.git dir [ "ls-tree"; "-r"; "--full-tree"; c ]).out) in
  let flash line =
    match String.split_on_char '\t' line with
    | [ meta; path ] when Filename.dirname path = project && Filename.check_suffix path ".json" ->
        let sha = List.nth (String.split_on_char ' ' meta) 2 in
        Option.map (fun j -> (Filename.chop_suffix (Filename.basename path) ".json", j)) (json_of dir sha)
    | _ -> None
  in
  List.filter_map flash (String.split_on_char '\n' listed)

let newer (a : string * Jx.t) (b : string * Jx.t) =
  let t (_, j) = Option.value (Jx.float_opt j "t") ~default:0. in
  if t b > t a then b else a

let flashes dir ~project =
  let all = List.concat_map (fun ref -> flashes_at dir ~project (Board_obj.tip dir ref)) [ "refs/remotes/origin/p8-now"; "refs/heads/p8-now" ] in
  let agents = List.sort_uniq compare (List.map fst all) in
  List.map
    (fun a -> snd (List.fold_left newer (List.find (fun (b, _) -> b = a) all) (List.filter (fun (b, _) -> b = a) all)))
    agents

let sync = Board_sync.sync
