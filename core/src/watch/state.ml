let ( let* ) = Result.bind
let sprintf = Printf.sprintf

type t = { fields : (string * Jx.t) list; said : (string * string option) list; roster : Jx.t list }

module Str_cut = struct
  (* The text before the first [sep] and after it. *)
  let cut s sep =
    let n = String.length sep in
    let rec at i = if i + n > String.length s then None else if String.sub s i n = sep then Some (String.sub s 0 i, String.sub s (i + n) (String.length s - i - n)) else at (i + 1) in
    at 0
end

let strings l = `List (List.map (fun s -> `String s) l)

(* A commit as the object reader gives it, with no start of Git: its first parent, its subject and its body. *)
let commit (p : Project.t) name =
  match Board_store.read p.repo name with
  | Ok (Some { kind = Board_loose.Commit; data; hash }) ->
      let head, message = match Str_cut.cut data "\n\n" with Some (h, m) -> (h, m) | None -> (data, "") in
      let parent = List.find_map (fun l -> if String.starts_with ~prefix:"parent " l then Some (String.sub l 7 (String.length l - 7)) else None) (String.split_on_char '\n' head) in
      let subject, body = match Str_cut.cut message "\n\n" with Some (s, b) -> (s, b) | None -> (message, "") in
      Some (hash, parent, String.concat " " (String.split_on_char '\n' (String.trim subject)), body, message)
  | Ok _ | Error _ -> None

(* The newest of the latest commits on a branch of builds that names the project, as one line of JSON in its body. *)
let rec recorded p ~words name n =
  match commit p name with
  | None -> None
  | Some (_, _, _, body, message) when Str_cut.cut message words <> None ->
      if String.starts_with ~prefix:"{" (String.trim body) then Result.to_option (Jx.parse (List.hd (String.split_on_char '\n' (String.trim body)))) else None
  | Some (_, Some parent, _, _, _) when n > 1 -> recorded p ~words parent (n - 1)
  | Some _ -> None

(* The last build of the trunk this clone knows for the project: the newest of its own record and origin's. *)
let build (p : Project.t) =
  let last ref = recorded p ~words:(sprintf {|"project":"%s"|} p.schematic.name) ref 200 in
  let time b = Option.value (Jx.float_opt b "t") ~default:0. in
  let newer best b = match best with Some a when time a >= time b -> best | _ -> Some b in
  match List.fold_left newer None (List.filter_map last [ "refs/heads/p8-builds"; "refs/remotes/origin/p8-builds" ]) with
  | None -> `Null
  | Some b -> `Assoc [ ("commit", Jx.field b "commit"); ("passed", `Bool (not (Jx.bool b "broke"))); ("t", Jx.field b "t") ]

let trunk (p : Project.t) =
  match commit p "HEAD" with
  | Some (hash, _, subject, _, _) -> `Assoc [ ("commit", `String hash); ("subject", `String subject); ("build", build p) ]
  | None -> `Assoc [ ("commit", `Null); ("subject", `Null); ("build", build p) ]

let oversubscribed working serves =
  let n = List.length working in
  if n <= serves then []
  else [ sprintf "fault line: %d agents are working and this machine can serve %d. Every wall-clock figure is %d/%d times its processor time. Park a card or raise flow.agents." n serves n serves ]

let written_at now =
  let t = Unix.gmtime now in
  sprintf "%04d-%02d-%02d %02d:%02d:%02d UTC" (t.tm_year + 1900) (t.tm_mon + 1) t.tm_mday t.tm_hour t.tm_min t.tm_sec

let list_of j key = match List.assoc_opt key j with Some (`List l) -> l | _ -> []

let read (m : Moment.t) ~fresh =
  let p = m.project in
  let* needs = Needs.read m in
  let newest = List.nth_opt (List.rev m.events) 0 in
  let* folder = Folder.read p ~fresh:(fresh || Faults.fresh newest) in
  let who = Roster.read m needs in
  let agents = Roster.to_json m who in
  let roster = list_of agents "roster" in
  let working = List.filter_map (fun r -> if Jx.str r "state" = "working" then Some (Jx.str r "agent") else None) roster in
  let serves = Settings.number p.config "flow.agents" and limit = Standing.limit m in
  let drawn = List.map (fun c -> Jx.str c "id") (Jx.list p.schematic.raw "cards") in
  let free = List.filter_map (fun (n : Needs.t) -> if Needs.unclaimed n then Some n.t else None) needs in
  let oldest = match free with [] -> `Null | t :: ts -> `Float (Standing.tenth ((m.now -. List.fold_left Float.min t ts) /. 60.)) in
  let open_cards = List.sort compare (List.filter_map (fun (c : Card_types.card) -> if c.status = Open then Some c.id else None) m.cards) in
  let faults = Faults.lines m folder needs @ List.map (function `String s -> s | _ -> "") (list_of agents "no_sign") @ oversubscribed working serves in
  Ok
    { fields =
        [ ("project", `String p.schematic.name); ("written", `Float (Standing.tenth m.now)); ("written_at", `String (written_at m.now));
          ("working", strings working); ("serves", `Int serves); ("processors", `Int (Settings.processors ()));
          ("agents", `List (list_of agents "agents")); ("roster", `List roster); ("open_cards", strings open_cards);
          ("open_unheld", strings Watch_idle.(overdue ~now:m.now ~limit (free ~drawn m.events m.cards)));
          ("needs_unclaimed", `Assoc [ ("count", `Int (List.length free)); ("oldest_minutes", oldest) ]); ("faults", strings faults); ("trunk", trunk p) ];
      said = Roster.lines who; roster }

let file t = Board_json.pretty (`Assoc t.fields) ^ "\n"

let follower ?(worked = []) (p : Project.t) =
  let write ~parent ~files ~event =
    let* m = Moment.read p ~at:parent ~changed:files ~event:(Some event) ~worked in
    Result.map file (read m ~fresh:false)
  in
  { Board.path = p.schematic.name ^ "/state.json"; write }

let undelivered (m : Moment.t) =
  let limit = Standing.limit m in
  Watch_undelivered.(faults m.project ~now:m.now ~limit (waiting m.events m.cards))

let to_json t ~undelivered =
  let faults = match List.assoc_opt "faults" t.fields with Some (`List l) -> l | _ -> [] in
  `Assoc (("faults", `List (faults @ List.map (fun s -> `String s) undelivered)) :: List.remove_assoc "faults" t.fields)

let field t key = Option.value (List.assoc_opt key t.fields) ~default:`Null
let texts j = match j with `List l -> List.filter_map (function `String s -> Some s | _ -> None) l | _ -> []

let machine t =
  let count state = List.length (List.filter (fun r -> Jx.str r "state" = state) t.roster) in
  let working = texts (field t "working") in
  sprintf "%s: %d agents working of %d the machine can serve (%d processors)%s. %d blocked, %d stopped, %d finished"
    (Jx.str (`Assoc t.fields) "project")
    (List.length working) (Option.value (Jx.int_opt (`Assoc t.fields) "serves") ~default:0) (Option.value (Jx.int_opt (`Assoc t.fields) "processors") ~default:0)
    (if working = [] then "" else ": " ^ String.concat ", " working) (count "blocked") (count "stopped") (count "finished")

let lines t ~undelivered =
  let build = Jx.field (field t "trunk") "build" in
  let last =
    if build = `Null then "no build of the trunk is on record"
    else
      let c = Jx.str build "commit" in
      sprintf "the last trunk build, of %s, %s" (String.sub c 0 (min 8 (String.length c))) (if Jx.bool build "passed" then "passed" else "failed")
  in
  let unheld = texts (field t "open_unheld") and needs = field t "needs_unclaimed" in
  let count = Option.value (Jx.int_opt needs "count") ~default:0 in
  let oldest = if count = 0 then "" else sprintf ", the oldest waiting %s minutes" (Board_json.line (Jx.field needs "oldest_minutes")) in
  let commit = Option.value (Jx.str_opt (field t "trunk") "commit") ~default:"None" in
  [ machine t ]
  @ List.concat_map (fun (l, w) -> List.filter (( <> ) "") (l :: Option.to_list w)) t.said
  @ [ sprintf "%d open cards with no agent%s" (List.length unheld) (if unheld = [] then "" else ": " ^ String.concat ", " unheld); sprintf "%d unclaimed needs%s" count oldest ]
  @ texts (field t "faults") @ undelivered
  @ [ sprintf "trunk at %s, %s" (String.sub commit 0 (min 8 (String.length commit))) last; "state written " ^ Jx.str (`Assoc t.fields) "written_at" ]
