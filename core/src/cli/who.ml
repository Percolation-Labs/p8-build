type answer = Free | Held of { hold : Lease.hold; left : float option } | Lapsed of Lease.hold

let answer ?step_cap_minutes seen ~now ~term_minutes ~holds thing =
  match Lease.ask ?step_cap_minutes ~now ~term_minutes seen ~holds ~card:"" ~things:[ thing ] with
  | Lease.Granted -> Free
  | Lease.Refused ((hold, left) :: _) -> Held { hold; left }
  | Lease.Taken_over ((hold, _) :: _) -> Lapsed hold
  | Lease.Refused [] | Lease.Taken_over [] -> Free

let held (h : Lease.hold) =
  [ ("card", `String h.card); ("holder", `String h.holder); ("kept", `Bool (match h.by with Lease.Kept -> true | Lease.In_hand -> false)) ]

let until ~now m =
  let at = Unix.gmtime (now +. (m *. 60.)) in
  Printf.sprintf "%02d:%02d" at.tm_hour at.tm_min

(* What is asked about, by its own key: a file by [path], a module's contract by [contract]. *)
let named = function Lease.File p -> ("path", `String p) | Lease.Contract m -> ("contract", `String m)

let line ~now thing = function
  | Free -> `Assoc [ named thing ]
  | Lapsed h -> `Assoc ((named thing :: held h) @ [ ("lapsed", `Bool true) ])
  | Held { hold; left = None } -> `Assoc (named thing :: held hold)
  | Held { hold; left = Some m } -> `Assoc ((named thing :: held hold) @ [ ("left", `Float m); ("until", `String (until ~now m)) ])

(* Each thing asked about with its answer, and the cards it was read from, in the order of their ids. *)
let answers (p : Project.t) things =
  let term_minutes = Asking.term p.config.raw_config and step_cap_minutes = Asking.step_cap p.config.raw_config in
  Result.bind (Clock.now ()) (fun now ->
      Result.map
        (fun (seen, holds) -> (now, holds, List.map (fun t -> (t, answer ~step_cap_minutes seen ~now ~term_minutes ~holds t)) things))
        (Ground.read_board p []))

let run (p : Project.t) things =
  match answers p things with
  | Error e -> prerr_endline ("p8b: could not read the clock or the board, so nobody's hold is known: " ^ e); 1
  | Ok (now, _, found) -> List.iter (fun (t, a) -> print_endline (Jx.to_line (line ~now t a))) found; 0

(* ---- in words ---- *)

let sprintf = Printf.sprintf

let held_words ~now = function
  | Free -> "nobody has it open"
  | Lapsed h -> sprintf "leased by %s on card %s, whose lease ran out: the next open takes it" h.holder h.card
  | Held { hold = h; left } ->
      let until = match left with Some m -> sprintf " until %s UTC" (until ~now m) | None -> ", its lease not yet started" in
      sprintf "leased by %s on card %s%s" h.holder h.card until

let works ~holds (cards : Card_types.card list) path module_ =
  let in_hand (c : Card_types.card) = c.status = Doing && Option.fold ~none:false ~some:(fun m -> List.mem m c.surface) module_ in
  match List.find_opt (fun (h : Lease.hold) -> h.thing = Lease.File path) holds with
  | Some h -> Some (h.card, h.holder)
  | None -> Option.map (fun (c : Card_types.card) -> (c.id, Option.value c.owner ~default:"?")) (List.find_opt in_hand cards)

let file_falls s ~now ~holds ~cards ~nested path answer =
  match (List.find_opt (fun n -> String.starts_with ~prefix:(n ^ "/") path) nested, Ownership.owners s path) with
  | Some n, _ ->
      sprintf "%s: inside the nested project %s. Its own modules and cards hold it, and no card of this project can. Run p8 from that folder." path n
  | None, [] ->
      sprintf "%s: a hole in the schematic. It belongs to no module, so nobody can commit it. Record it with p8 need .p8/schematic.json" path
  | None, m :: _ ->
      let works = match works ~holds cards path (Some m) with Some (card, holder) -> sprintf "where card %s (%s) works" card holder | None -> "where no card in hand works" in
      sprintf "%s: module %s, %s, %s" path m works (held_words ~now answer)

(* The modules a folder has files of, and those with a home in it that hold no file yet. *)
let folder_falls s ~files ~nested path =
  let top = String.concat "/" (List.filter (fun part -> part <> "" && part <> ".") (String.split_on_char '/' path)) in
  let own f = not (List.exists (fun n -> String.starts_with ~prefix:(n ^ "/") f) nested) in
  let of_files = List.concat_map (fun f -> if own f then List.filteri (fun i _ -> i = 0) (Ownership.owners s f) else []) files in
  let homed = List.filter_map (fun (id, homes, _) -> if List.exists (fun h -> String.starts_with ~prefix:(top ^ "/") (h ^ "/")) homes then Some id else None) (Ownership.claims s) in
  match List.sort_uniq compare (of_files @ homed) with
  | [] -> sprintf "%s: a folder with no file of any module" path
  | found -> sprintf "%s: a folder with files of the module%s %s. Ask for a file to see who holds it." path (if List.length found > 1 then "s" else "") (String.concat ", " found)

let listed (p : Project.t) words = Result.map (fun out -> List.filter (( <> ) "") (String.split_on_char '\000' out)) (Git.read p.root ("ls-files" :: "-z" :: words))

let nested p =
  let found = listed p [ "--cached"; "--others"; "--exclude-standard"; "--"; ":(glob)**/.p8/schematic.json" ] in
  Result.map (fun found -> List.filter (( <> ) "") (Git.roots_of_listing (String.concat "\n" found))) found

let falls (p : Project.t) paths =
  let ( let* ) = Result.bind in
  let* nested = nested p in
  let* now, holds, answers = answers p (List.map (fun path -> Lease.File path) paths) in
  let* cards = Board.cards p.repo ~project:p.schematic.name in
  let cards = List.sort (fun (a : Card_types.card) (b : Card_types.card) -> compare a.id b.id) cards in
  let line path (_, answer) =
    let on_disk = Filename.concat p.root path and inside = List.exists (fun n -> String.starts_with ~prefix:(n ^ "/") path) nested in
    if Sys.file_exists on_disk && Sys.is_directory on_disk && not inside then
      Result.map (fun files -> folder_falls p.schematic ~files ~nested path) (listed p [ "--"; path ])
    else Ok (file_falls p.schematic ~now ~holds ~cards ~nested path answer)
  in
  List.fold_right2 (fun path a rest -> let* said = line path a in Result.map (List.cons said) rest) paths answers (Ok [])
