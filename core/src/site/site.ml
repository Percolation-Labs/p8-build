type inputs = {
  generated : string;
  commit : string option;
  schematic : Schematic.t;
  config : Schematic.config;
  board : Jx.t list;
  events : Git.event list;
  trunk : Git.commit list;
  clauses : Clause.state;
  stages : Stage.report list;
  faults : (string list * Faults.fault list) option;
  trunk_builds : Git.event list;
  last_trunk : Jx.t option;
  flashed : string list;
  stated : bool;
  topology : Played.edge list * Played.thing list;
}

(* What the page needs out of the event log, read once for the whole site. Building the facts is a pass over the
   events for every card on the board, and so is finding a card's last progress, so a site that reads either per
   card costs cards times events. Both are read here once and every card looks its own up. *)
type history = { fact : (string, Jx.t) Hashtbl.t; progress : (string, Git.event) Hashtbl.t; test_runs : Jx.t list }

let ( let* ) = Result.bind
let signal_branch = "p8-now"
let str s = `String s
let strs l = `List (List.map str l)
let opt_str = function Some s -> `String s | None -> `Null
let count p l = List.length (List.filter p l)
let facts_of kind facts = List.filter (fun f -> Jx.str_opt f "fact" = Some kind) facts

let history_of (events : Git.event list) =
  let all = Db.facts ~trunk:[] ~events () in
  let fact = Hashtbl.create 64 and progress = Hashtbl.create 64 in
  let put tbl id v = match id with Some id -> Hashtbl.replace tbl id v | None -> () in
  List.iter (fun f -> put fact (Jx.str_opt f "card") f) (facts_of "card" all);
  List.iter (fun (e : Git.event) -> if e.kind = Git.Progress then put progress e.card e) events;
  { fact; progress; test_runs = facts_of "test_run" all }

let clause_json (c : Clause.t) = `Assoc [ ("id", str c.id); ("text", str c.text); ("commit", str c.commit) ]

let clauses_json (s : Schematic.t) (st : Clause.state) =
  let group (prefix, cs) =
    let owner = Option.map (fun (m : Schematic.module_) -> m.id) (Schematic.module_of_prefix s prefix) in
    `Assoc [ ("prefix", str prefix); ("module", opt_str owner); ("clauses", `List (List.map clause_json cs)) ]
  in
  `Assoc
    [ ("live", `List (List.map group (Book.by_prefix st.live))); ("superseded", `List (List.map clause_json st.dead));
      ("stories", `List (List.map clause_json (List.filter Clause.is_story st.live))) ]

(* Where a card had got to when the site was built: the last progress message for it on the record.
   The page shows this until a newer flash on the signal branch replaces it. *)
let progress_json h card_id =
  match Hashtbl.find_opt h.progress card_id with
  | None -> `Null
  | Some (e : Git.event) ->
      let of_flash key = Jx.field e.json key in
      `Assoc
        [ ("t", `Float e.t); ("agent", opt_str e.agent); ("card", str card_id); ("step", of_flash "step"); ("of", of_flash "of");
          ("note", of_flash "note") ]

(* What the page needs to follow the signal: the branch, the folder of this project on it, and the agents to read.
   Only an agent that has a file on the signal is named, so the page never asks for a file that is not there. *)
let signal_json i =
  `Assoc [ ("branch", str signal_branch); ("project", str i.schematic.name); ("agents", strs (List.sort_uniq compare i.flashed)) ]

(* Where the page reads the live state of the board, and whether that file was there when the site was built.
   The page asks for it only then, so a project whose tool writes no state makes no request that fails. *)
let state_json i = `Assoc [ ("branch", str "p8-board"); ("project", str i.schematic.name); ("written", `Bool i.stated) ]

(* The modules a card works on, as the schematic file names them, or else as the board does. A card that names none
   works on its own module. *)
let surface_json (s : Schematic.t) (c : Schematic.card) on_board =
  let named j = match Jx.strings j "surface" with [] -> None | l -> Some l in
  let drawn = List.find_opt (fun j -> Jx.str_opt j "id" = Some c.card_id) (Jx.list s.raw "cards") in
  strs (Option.value ~default:[ c.module_id ] (List.find_map (fun j -> Option.bind j named) [ drawn; on_board ]))

(* The cards the board holds that the schematic does not draw: a card opened on the board, by p8 take or by a
   contract change, is a card of the project like any other. *)
let board_only i =
  let drawn id = List.exists (fun (c : Schematic.card) -> c.card_id = id) i.schematic.cards in
  let card b =
    match Jx.str_opt b "id" with
    | Some id when not (drawn id) -> Some { Schematic.card_id = id; module_id = Jx.str b "module"; title = Jx.str ~default:id b "title"; box = [] }
    | _ -> None
  in
  List.filter_map card i.board

(* A card, drawn in the schematic or opened on the board, with its state from the board and its times from the event log. *)
let card_json i h (c : Schematic.card) =
  let on_board = List.find_opt (fun b -> Jx.str_opt b "id" = Some c.card_id) i.board in
  let fact = Hashtbl.find_opt h.fact c.card_id in
  let from src key = match src with Some j -> Jx.field j key | None -> `Null in
  `Assoc
    [ ("id", str c.card_id); ("module", str c.module_id); ("title", str c.title); ("box", strs c.box); ("surface", surface_json i.schematic c on_board);
      ("status", str (match on_board with Some b -> Jx.str ~default:"open" b "status" | None -> "open"));
      ("owner", from on_board "owner"); ("claimed", from fact "claimed"); ("done", from fact "done");
      ("secs", from fact "secs"); ("commits", match fact with Some f -> Jx.field f "commits" | None -> `Int 0);
      ("progress", progress_json h c.card_id) ]

let test_runs_json i module_id =
  let runs = List.filter (fun (e : Git.event) -> e.kind = Git.Test && Jx.str_opt e.json "module" = Some module_id) i.events in
  let last key = match List.rev runs with e :: _ -> Jx.field e.json key | [] -> `Null in
  `Assoc [ ("runs", `Int (List.length runs)); ("last_secs", last "secs"); ("last_rc", last "rc") ]

let module_faults_json i module_id =
  match i.faults with
  | None -> `Null
  | Some (_, planted) -> (
      match List.find_opt (fun (id, _, _) -> id = module_id) (Faults.per_module planted) with
      | Some (_, n, caught) -> `Assoc [ ("planted", `Int n); ("caught", `Int caught) ]
      | None -> `Null)

(* A test belongs to a module when it sits in tests/<module>/, the layout every project shares. *)
let module_tests i module_id =
  let prefix = "tests/" ^ module_id ^ "/" in
  let mine t = String.length t > String.length prefix && String.sub t 0 (String.length prefix) = prefix in
  match i.faults with Some (tests, _) -> List.filter mine tests | None -> []

(* [known] is the cards a module takes its state from: the drawn ones, then the finished ones that left the drawing. *)
let module_json i h known (m : Schematic.module_) =
  let card = List.find_opt (fun (c : Schematic.card) -> c.module_id = m.id) known in
  let state = Option.map (card_json i h) card in
  let of_card key = match state with Some j -> Jx.field j key | None -> `Null in
  let mine = List.filter (fun (c : Clause.t) -> m.prefix <> "" && Clause.prefix c.id = m.prefix) i.clauses.live in
  `Assoc
    [ ("id", str m.id); ("name", str m.name); ("layer", str m.layer); ("tier", opt_str m.tier); ("prefix", str m.prefix);
      ("card", of_card "id"); ("status", of_card "status"); ("owner", of_card "owner");
      ("clauses", strs (List.map (fun (c : Clause.t) -> c.id) mine)); ("test_runs", test_runs_json i m.id);
      ("tests", strs (module_tests i m.id)); ("faults", module_faults_json i m.id) ]

let agents_json i =
  let named = List.filter_map (fun (e : Git.event) -> e.agent) i.events @ List.map (fun (c : Git.commit) -> c.author) i.trunk in
  let agent a =
    let mine = List.filter (fun (e : Git.event) -> e.agent = Some a) i.events in
    let kind k = `Int (count (fun (e : Git.event) -> e.kind = k) mine) in
    let last = List.fold_left (fun acc (e : Git.event) -> max acc e.t) 0. mine in
    `Assoc
      [ ("agent", str a); ("trunk_commits", `Int (count (fun (c : Git.commit) -> c.author = a) i.trunk)); ("claims", kind Git.Claim);
        ("closed", kind Git.Done); ("test_runs", kind Git.Test); ("events", `Int (List.length mine));
        ("last_seen", if mine = [] then `Null else `Float last) ]
  in
  `List (List.map agent (List.sort_uniq compare named))

let events_json i h =
  let name (e : Git.event) = Git.kind_name e.kind in
  let kinds = List.sort_uniq compare (List.map name i.events) in
  let by_kind = List.map (fun k -> (k, `Int (count (fun e -> name e = k) i.events))) kinds in
  `Assoc
    [ ("count", `Int (List.length i.events)); ("by_kind", `Assoc by_kind);
      ("test_runs", `List h.test_runs) ]

let stage_json (r : Stage.report) =
  let detail = if r.outcome.status = Stage.Fail then List.filteri (fun n _ -> n < 50) r.outcome.detail else [] in
  `Assoc
    [ ("name", str r.stage.name); ("result", str (Stage.word r.outcome.status)); ("seconds", `Float (Float.round (r.seconds *. 100.) /. 100.));
      ("gates", `Bool r.stage.gates); ("summary", str r.outcome.summary); ("detail", strs detail) ]

let faults_json = function
  | None -> `Null
  | Some (tests, planted) ->
      let r = Faults.analyse ~tests planted in
      let per (id, n, caught) = `Assoc [ ("module", str id); ("planted", `Int n); ("caught", `Int caught) ] in
      let lost (f : Faults.fault) = `Assoc [ ("module", str f.module_id); ("kind", str f.kind); ("line", `Int f.line) ] in
      let test (id, caught, own) = `Assoc [ ("id", str id); ("caught", `Int caught); ("own", `Int own) ] in
      `Assoc
        [ ("planted", `Int r.planted); ("caught", `Int r.caught); ("modules", `List (List.map per (Faults.per_module planted)));
          ("uncaught", `List (List.map lost r.uncaught)); ("idle_tests", strs r.idle); ("tests", `List (List.map test r.per_test)) ]

(* Merges per break is read off these: every recorded build of the trunk, the merges each covered and whether it broke. *)
let trunk_json i =
  let covered (e : Git.event) = Option.value (Jx.int_opt e.json "covered") ~default:0 in
  `Assoc
    [ ("last", Option.value i.last_trunk ~default:`Null); ("builds", `List (List.map (fun (e : Git.event) -> e.json) i.trunk_builds));
      ("merges", `Int (List.fold_left (fun n e -> n + covered e) 0 i.trunk_builds));
      ("breaks", `Int (count (fun (e : Git.event) -> Jx.bool e.json "broke") i.trunk_builds)) ]

(* [flow.quiet_minutes] as the settings hold it, 10 when they do not. Asking.term reads it the same way for the tool;
   the site may not use cli, so the reading belongs in Schematic, where a need asks for it. *)
let term_minutes (config : Schematic.config) =
  match Jx.int_opt (Jx.field config.raw_config "flow") "quiet_minutes" with Some n when n > 0 -> n | Some _ | None -> 10

let motifs_json i =
  let term_minutes = term_minutes i.config in
  Replay.json ~term_minutes (Motif.find ~term_minutes ~cards:(Motif.cards_of_board i.board) i.events)

let data i =
  let s = i.schematic in
  let h = history_of i.events and known = s.cards @ Schematic.finished s i.board in
  `Assoc
    [ ("format", `Int 1); ("generated", str i.generated); ("commit", opt_str i.commit);
      ("project", `Assoc [ ("name", str s.name); ("package", str s.package); ("about", str s.about); ("status", str s.status); ("tiers", strs s.tiers) ]);
      ("modules", `List (List.map (module_json i h known) s.modules));
      ("arrows", `List (List.map (fun (a, b) -> `Assoc [ ("from", str a); ("to", str b) ]) s.arrows));
      ("cards", `List (List.map (card_json i h) (s.cards @ board_only i))); ("agents", agents_json i); ("events", events_json i h);
      ("clauses", clauses_json s i.clauses); ("settings", i.config.raw_config);
      ("build", `Assoc [ ("stages", `List (List.map stage_json i.stages)) ]); ("faults", faults_json i.faults); ("trunk", trunk_json i); ("signal", signal_json i);
      ("state", state_json i); ("motifs", motifs_json i); ("edges", Played.json i.topology) ]

(* [s] with the first [sub] in it replaced by [by]. *)
let replace_first ~sub ~by s =
  let n = String.length sub in
  let rec find i = if i + n > String.length s then None else if String.sub s i n = sub then Some i else find (i + 1) in
  match find 0 with None -> s | Some i -> String.sub s 0 i ^ by ^ String.sub s (i + n) (String.length s - i - n)

(* The shell names each part as a file, which is how the page is worked on. The page written holds them inside it. *)
let inline ~shell ~parts =
  let set page (name, text) =
    let named, held =
      if Filename.check_suffix name ".css" then (Printf.sprintf {|<link rel="stylesheet" href="%s">|} name, "<style>\n" ^ text ^ "</style>")
      else (Printf.sprintf {|<script src="%s"></script>|} name, "<script>\n" ^ text ^ "</script>")
    in
    replace_first ~sub:named ~by:held page
  in
  List.fold_left set shell parts

let page = inline ~shell:Site_page.shell ~parts:Site_page.parts
let files = [ "data.json"; "data.js"; "index.html" ]
let data_js j = "window.P8_DATA = " ^ Jx.to_line j ^ ";\n"

let write ~dir j =
  Proc.mkdir_p dir;
  Proc.write_file (Filename.concat dir "data.json") (Yojson.Safe.pretty_to_string j ^ "\n");
  Proc.write_file (Filename.concat dir "data.js") (data_js j);
  Proc.write_file (Filename.concat dir "index.html") page

let now_utc () =
  let t = Unix.gmtime (Unix.time ()) in
  Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02dZ" (t.tm_year + 1900) (t.tm_mon + 1) t.tm_mday t.tm_hour t.tm_min t.tm_sec

(* The paths under one folder of a branch, or the error Git gave, so that a branch Git cannot read never looks like
   an empty one. A branch that is not there holds nothing. *)
let listed root ~branch path =
  let* found = Git.lookup_ref root branch in
  match found with
  | None -> Ok []
  | Some r ->
      match Git.git root [ "ls-tree"; "--full-tree"; "--name-only"; r; path ] with
      | Error (f : Proc.failure) ->
          Error (Printf.sprintf "git ls-tree %s %s in %s: %s" r path root (String.trim f.printed.Proc.err))
      | Ok listing -> Ok (List.filter (fun l -> l <> "") (String.split_on_char '\n' listing.Proc.out))

(* The agents with a file in the project's folder on the signal branch. *)
let flashed root ~project =
  let* paths = listed root ~branch:signal_branch (project ^ "/") in
  Ok (List.filter_map (fun p -> if Filename.check_suffix p ".json" then Some (Filename.chop_suffix (Filename.basename p) ".json") else None) paths)

(* Whether the board holds the live state the page reads. *)
let stated root ~project =
  let* paths = listed root ~branch:"p8-board" (project ^ "/state.json") in
  Ok (paths <> [])

let kept file = if Sys.file_exists file then Result.to_option (Jx.parse (Proc.read_file file)) else None


(* What the site shows, every read of Git done once; the first read that fails is the stage's error. *)
let inputs_of (p : Project.t) earlier =
  let name = p.schematic.name in
  let* board = Git.read_board_cards p.root ~project:name in
  let* events = Git.read_events p.root ~project:name in
  let* trunk = Git.trunk p.root in
  let* clauses = Git.clauses p.root in
  let* commit = Git.head p.root in
  let* trunk_builds = Git.read_events ~branch:"p8-builds" p.root ~project:name in
  let* topology = Played.of_schematic p.schematic.raw in
  let* flashed = flashed p.root ~project:name in
  let* stated = stated p.root ~project:name in
  Ok
    { generated = now_utc (); commit; schematic = p.schematic; config = p.config; board; events; trunk;
      clauses; stages = earlier; faults = Option.map Faults.of_json (kept (Db.faults_path ~git_dir:p.git_dir ~project:name));
      trunk_builds; last_trunk = kept (Db.trunk_path ~git_dir:p.git_dir ~project:name); flashed; stated; topology }

let stage (c : Registry.context) earlier =
  let p = c.project in
  match inputs_of p earlier with
  | Error e -> Stage.fail ("could not read the history: " ^ e)
  | Ok i ->
      let dir = Option.value (c.option "site-dir") ~default:(List.fold_left Filename.concat p.root [ ".p8"; "site" ]) in
      write ~dir (data i);
      Stage.pass (Printf.sprintf "%d files in %s" (List.length files) dir)

(* The site shows what every other stage found, so it follows them all. *)
let () =
  Registry.register
    { name = "site"; after = [ "check"; "test"; "faults"; "trunk"; "book"; "db" ];
      summary = "write a static, read-only view of the project: data.json, data.js and index.html";
      options = [ ("site-dir", "DIR", "write the site here (default: <project>/.p8/site)") ]; flags = []; opt_in = false; raw = None;
      make = (fun c -> { Stage.name = "site"; gates = false; run = stage c }) }
