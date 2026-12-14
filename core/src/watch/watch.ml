(* unsaid: the cards free to take and not told of yet, as the board stood at the commit beside them. *)
type t = {
  project : Project.t;
  names : string list;
  me : string;
  mark : string;
  told : string;
  state_by : string list;
  mutable unsaid : string * Watch_idle.spell list;
  mutable undelivered : string * Watch_undelivered.late list;  (** the done cards that origin's trunk lacks and that are not told of yet, likewise *)
  mutable hands : string * Watch_stopped.hand list;  (** the cards in hand whose holder is not told of as stopped, at the commit beside them *)
  mutable looked : float;  (** the last look, and when this machine last woke from a sleep that came between two *)
  mutable woke : float;
  mutable unknown : string list;  (** the kinds of event this p8 has no case for that it has said it skips, this run *)
}

let ( let* ) = Result.bind
let board = "refs/heads/p8-board"

let start ?(state_by = []) (project : Project.t) ~names =
  let names = List.filter (( <> ) "") (List.map String.trim (String.split_on_char ',' names)) in
  let plain = String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' -> true | _ -> false) in
  match names with
  | me :: _ when List.for_all plain names ->
      let ref_ kind = Printf.sprintf "refs/p8/%s/%s/%s" kind project.schematic.name me in
      Ok { project; names; me; mark = ref_ "watch"; told = ref_ "idle"; state_by; unsaid = ("", []); undelivered = ("", []); hands = ("", []); looked = 0.; woke = 0.; unknown = [] }
  | _ -> Error "say who listens: --for <name>[,<name>...], in letters, digits, - and _"

(* A message a person sends, as the global type Event has it: its kind, who wrote it, whom to and its words. *)
type sent = Sent_note | Sent_steer | Sent_need

let word = function Sent_note -> "note" | Sent_steer -> "steer" | Sent_need -> "need"

type said = { kind : sent; from : string; to_ : string option; card : string option; words : string }

let said (e : Event_types.event) : said option =
  match e.body with
  | Note n -> Some { kind = Sent_note; from = n.agent; to_ = n.to_; card = n.card; words = n.text }
  | Steer s -> Some { kind = Sent_steer; from = s.agent; to_ = s.to_; card = s.card; words = s.text }
  | Need n -> Some { kind = Sent_need; from = n.agent; to_ = None; card = n.card; words = n.why }
  | _ -> None

let wanted names (e : Event_types.event) =
  match said e with
  | None -> false
  | Some s ->
      let stray = List.mem "coordinator" names && (s.from = "supervisor" || (s.to_ = None && s.kind <> Sent_need)) in
      (not (List.mem s.from names)) && (s.to_ = Some "all" || Option.fold ~none:false ~some:(fun t -> List.mem t names) s.to_ || stray)

let one_line = String.map (fun c -> if Char.code c < 32 || Char.code c = 127 then ' ' else c)

let clock t = let at = Unix.gmtime t in Printf.sprintf "%02d:%02d:%02d" at.tm_hour at.tm_min at.tm_sec

let line (e : Event_types.event) =
  match said e with
  | Some s ->
      Printf.sprintf "%s %s from %s to %s%s: %s" (clock e.t) (word s.kind) s.from (Option.value s.to_ ~default:"nobody by name")
        (match s.card with Some c -> " on " ^ c | None -> "") (one_line s.words)
  | None -> Printf.sprintf "%s %s" (clock e.t) (one_line (Board_json.line (Event_types.event_to_json e)))

(* A message on the board that is not an Event: told to the coordinator, so the writer's fault is seen and not lost. *)
let unread_line ((e : Git.event), why) =
  Printf.sprintf "%s unread: a message on the board is not an Event, so it cannot be handed over: %s" (clock e.t) (one_line why)

let raw ?stdin w args =
  let said (f : Proc.failure) = String.trim (if f.printed.Proc.err = "" then "git " ^ List.hd args ^ " failed" else f.printed.Proc.err) in
  match Proc.run ?stdin "git" ("-C" :: w.project.repo :: args) with Ok printed -> Ok printed.Proc.out | Error f -> Error (said f)

let git ?stdin w args = Result.map String.trim (raw ?stdin w args)

(* An empty P8_OFFLINE counts as not set, as it does in the Python tool. *)
let shared w = Option.value (Sys.getenv_opt "P8_OFFLINE") ~default:"" = "" && Result.is_ok (git w [ "remote"; "get-url"; "origin" ])

(* Where the board is now: on origin, or here in a project that has none. None when there is no board yet. *)
let tip w =
  if shared w then
    let* said = git w [ "ls-remote"; "origin"; board ] in
    Ok (match String.split_on_char '\t' said with sha :: _ :: _ -> Some sha | _ -> None)
  else Git.resolve w.project.repo board

(* A commit that cannot be read here is fetched, and if Git is what is broken the fetch says so. *)
let have w sha = match Git.resolve w.project.repo sha with Ok (Some _) -> Ok "" | _ -> git w [ "fetch"; "-q"; "--no-tags"; "origin"; board ]

(* A receipt is a commit with the tree of the board as it is, so it can undo nothing, but for the state file the tool
   writes for every board commit. The push moves the board only from the commit it was made on. If someone else was
   first, it is made again on theirs. The event is the global type Event's case seen, written by Board as every event is. *)
let rec receipt ?(tries = 5) w (s : said) =
  let t = one_line s.words in
  let said = Printf.sprintf "%s has your message: %s" w.me (if String.length t > 60 then String.sub t 0 60 ^ "..." else t) in
  let seen = Event_types.Seen { agent = w.me; text = said; to_ = Some s.from } in
  let message = { Board.author = w.me; body = seen; say = Printf.sprintf "%s: %s" w.me said } in
  let* at = tip w in
  let* at = Option.to_result ~none:"the board is gone" at in
  let* _ = have w at in
  let project = w.project.schematic.name in
  let text = Board.text ~project ~now:(Unix.gettimeofday ()) message in
  let event = List.fold_left (fun _ l -> l) "" (String.split_on_char '\n' (String.trim text)) in
  let* tree = Watch_state.tree ~repo:w.project.repo ~project ~state_by:w.state_by ~at ~event in
  let* made = git ~stdin:text w [ "-c"; "user.name=" ^ w.me; "-c"; "user.email=" ^ w.me ^ "@p8.local"; "commit-tree"; tree; "-p"; at ] in
  match if shared w then git w [ "push"; "-q"; "origin"; made ^ ":" ^ board ] else git w [ "update-ref"; board; made; at ] with
  | Ok _ -> Ok ()
  | Error _ when tries > 1 -> receipt ~tries:(tries - 1) w s
  | Error why -> Error why

(* An event of a kind this p8 has no case for was written by a newer p8: skipped, and said once a run, never an alarm. *)
let newer w kind =
  if List.mem kind w.unknown then None
  else (
    w.unknown <- kind :: w.unknown;
    Some (Printf.sprintf "the board has kinds this p8 doesn't know: %s; update p8. Events of that kind are skipped." kind, None))

(* A commit on the board that holds no event at all: told to the coordinator by name, never passed over in silence. *)
let stray_line ((c : Git.commit), why) =
  let subject = List.hd (String.split_on_char '\n' c.message) in
  Printf.sprintf "%s unread: the board commit %s by %s holds no event, so it cannot be handed over: %s: %s" (clock c.time)
    (String.sub c.sha 0 (min 8 (String.length c.sha))) c.author (one_line why) (one_line subject)

(* What is handed over of one message, in the order it came: an Event for one of these names, or one that is not an
   Event, told to the coordinator. *)
let heard w (e : Git.event) =
  match (Event_types.event_of_json e.json, Git.kind_name e.kind) with
  | Ok typed, _ when wanted w.names typed -> Some (line typed, said typed)
  | Ok _, _ -> None
  | Error _, kind when not (List.mem kind Event_types.event_kinds) -> newer w kind
  | Error why, _ -> if List.mem "coordinator" w.names then Some (unread_line (e, why), None) else None

(* A mark that is there and cannot be read is an error: read as no mark, it would be set anew and skip every message since. *)
let messages w now hand =
  let* last = Git.resolve w.project.repo w.mark in
  if last = Some now then Ok 0
  else
      let* _ = have w now in
      let* found = match last with None -> Ok [] | Some last -> Git.events_since w.project.repo ~project:w.project.schematic.name ~since:last now in
      let* strays = match last with Some since when List.mem "coordinator" w.names -> Git.strays_since w.project.repo ~since now | _ -> Ok [] in
      let mine = List.filter_map (heard w) found @ List.map (fun s -> (stray_line s, None)) strays in
      List.iter (fun (l, _) -> hand l) mine;
      let* _ = git w [ "update-ref"; w.mark; now ] in
      let unsaid s = match receipt w s with Ok () -> () | Error why -> prerr_endline ("p8b: no receipt was written: " ^ why) in
      List.iter (fun (_, s) -> Option.iter unsaid s) mine;
      Ok (List.length mine)

let lines text = List.filter (( <> ) "") (String.split_on_char '\n' text)

(* One card file read into the global type Card, or what is wrong with it, named by the card's id. *)
let card_at path text =
  let id = Filename.chop_suffix (Filename.basename path) ".json" in
  let read t = Result.bind (Jx.parse t) Card_types.card_of_json in
  match text with
  | None -> Error (Printf.sprintf "the card %s could not be read from the board" id)
  | Some t -> Result.map_error (fun e -> Printf.sprintf "the card %s is not a Card: %s" id e) (read t)

let rec all = function [] -> Ok [] | r :: rest -> let* x = r in let* xs = all rest in Ok (x :: xs)

(* Read at the commit origin has, because the board of this clone can be behind it. One Git process reads every card,
   and a card that is not a Card stops the read by name: it is never taken for one that holds nothing. *)
let cards w at =
  let* listed = git w [ "ls-tree"; "--full-tree"; "--name-only"; at; w.project.schematic.name ^ "/cards/" ] in
  let paths = List.filter (fun p -> Filename.check_suffix p ".json") (lines listed) in
  let asked = List.map (fun path -> at ^ ":" ^ path ^ "\n") paths in
  let* said = raw ~stdin:(String.concat "" asked) w [ "cat-file"; "--batch" ] in
  all (List.map2 card_at paths (Git.parse_batch said))

let told w = Result.value (Result.bind (git w [ "cat-file"; "-p"; w.told ]) Jx.parse) ~default:`Null

let unsaid_at w at =
  let drawn = List.map (fun c -> Jx.str c "id") (Jx.list w.project.schematic.raw "cards") in
  let* all = cards w at in
  if not (List.exists (fun (c : Card_types.card) -> c.status = Open) all) then Ok []
  else
    let* events = Git.events_at w.project.repo ~project:w.project.schematic.name at in
    let told = told w in
    Ok (List.filter (fun (s : Watch_idle.spell) -> Jx.float_opt told s.card <> Some s.free) (Watch_idle.free ~drawn events all))

(* One spell for each card, the last one told. It is kept in this clone, because telling it is no news to anybody else. *)
let remember w spells =
  let before = match told w with `Assoc kept -> List.filter (fun (id, _) -> not (List.mem_assoc id spells)) kept | _ -> [] in
  let* blob = git ~stdin:(Jx.to_line (`Assoc (before @ List.map (fun (id, t) -> (id, `Float t)) spells))) w [ "hash-object"; "-w"; "--stdin" ] in
  git w [ "update-ref"; w.told; blob ]

(* The same limit as the board's own fault lines. *)
let limit w = Watch_stopped.flow w.project "card_minutes" 10

(* The board is read again only when it moved. Until then time alone makes a card idle, and that costs no process. *)
let idle_cards w now at hand =
  let* () = if fst w.unsaid = at then Ok () else Result.map (fun spells -> w.unsaid <- (at, spells)) (unsaid_at w at) in
  let limit = limit w in
  let due, later = Watch_idle.told ~now ~limit (snd w.unsaid) in
  List.iter (fun s -> hand (one_line (Watch_idle.line ~now ~limit s))) due;
  w.unsaid <- (at, later);
  match if due = [] then Ok "" else remember w (List.map (fun (s : Watch_idle.spell) -> (s.card, s.free)) due) with
  | Ok _ -> Ok (List.length due)
  | Error why -> prerr_endline ("p8b: these idle cards will be told again at the next start: " ^ why); Ok (List.length due)

(* Flashes move no board, so they are fetched when the board moved, and when a holder seems to have stopped by those known. *)
let fetch_flashes w =
  if shared w then Result.map ignore (git w [ "fetch"; "-q"; "--no-tags"; "origin"; "+refs/heads/p8-now*:refs/remotes/origin/p8-now*" ]) else Ok ()

(* An origin with no such trunk holds nobody's work. *)
let fetch_trunk w = if shared w then ignore (git w [ "fetch"; "-q"; "--no-tags"; "origin"; "+refs/heads/main:" ^ Watch_stopped.trunk ])

(* Asked for only when an agent that committed has stopped. *)
let landed w stopped =
  if List.exists (fun (h : Watch_stopped.hand) -> h.commits > 0) stopped then fetch_trunk w;
  Watch_stopped.landed w.project stopped

(* After a sleep every agent of this machine is as quiet as the machine was, so each gets its minutes again. *)
let stopped_agents w now at hand =
  let minutes = float_of_int (Watch_stopped.term w.project) *. 60. in
  if w.looked > 0. && now -. w.looked > minutes /. 2. then w.woke <- now;
  w.looked <- now;
  let told = told w and key (h : Watch_stopped.hand) = "stopped:" ^ h.card in
  let read () =
    let* all = cards w at in
    let* () = if List.exists (fun (c : Card_types.card) -> c.status = Doing) all then fetch_flashes w else Ok () in
    let* hands = Watch_stopped.read w.project ~at ~now all in
    Ok (w.hands <- (at, List.filter (fun (h : Watch_stopped.hand) -> Jx.float_opt told (key h) <> Some h.last) hands))
  in
  let rested = now -. w.woke > minutes in
  let due () = if rested then List.filter (fun (h : Watch_stopped.hand) -> now > h.until) (snd w.hands) else [] in
  let* () = if fst w.hands <> at || due () <> [] then read () else Ok () in
  let stopped = due () in
  let finished = landed w stopped in
  List.iter (fun (h : Watch_stopped.hand) -> hand (one_line (Watch_stopped.line ~landed:(List.mem h.card finished) ~now h))) stopped;
  w.hands <- (at, List.filter (fun h -> not (List.mem h stopped)) (snd w.hands));
  let* _ = if stopped = [] then Ok "" else remember w (List.map (fun (h : Watch_stopped.hand) -> (key h, h.last)) stopped) in
  Ok (List.length stopped)

(* Judged by the trunk as this clone last saw it when the board moved, and by origin's own before anybody is told. *)
let undelivered_cards w now at hand =
  let key (l : Watch_undelivered.late) = "undelivered:" ^ l.card in
  let lacking lates =
    match if lates = [] then None else Watch_stopped.carried w.project with
    | None -> []
    | Some carried -> List.filter (fun (l : Watch_undelivered.late) -> not (List.mem l.card carried)) lates in
  let read () =
    let* all = cards w at in
    let* events = Git.events_at w.project.repo ~project:w.project.schematic.name at in
    let told = told w in
    let fresh = List.filter (fun (l : Watch_undelivered.late) -> Jx.float_opt told (key l) <> Some l.closed) (Watch_undelivered.waiting events all) in
    Ok (w.undelivered <- (at, lacking fresh))
  in
  let* () = if fst w.undelivered = at then Ok () else read () in
  let limit = limit w in
  if fst (Watch_undelivered.told ~now ~limit (snd w.undelivered)) <> [] then (
    fetch_trunk w;
    w.undelivered <- (at, lacking (snd w.undelivered)));
  let due, later = Watch_undelivered.told ~now ~limit (snd w.undelivered) in
  List.iter (fun l -> hand (one_line (Watch_undelivered.line ~now ~limit l))) due;
  w.undelivered <- (at, later);
  let* _ = if due = [] then Ok "" else remember w (List.map (fun (l : Watch_undelivered.late) -> (key l, l.closed)) due) in
  Ok (List.length due)

(* What was handed over counts, whatever could not be read after it. *)
let after heard more = match more () with Ok n -> Ok (heard + n) | Error _ when heard > 0 -> Ok heard | Error why -> Error why

let look ?(now = Unix.gettimeofday ()) w hand =
  let* at = tip w in
  match at with
  | None -> Ok 0
  | Some at -> (
      let* heard = messages w at hand in
      if not (List.mem "coordinator" w.names) then Ok heard
      else
        let* told = after heard (fun () -> stopped_agents w now at hand) in
        let* told = after told (fun () -> undelivered_cards w now at hand) in
        after told (fun () -> idle_cards w now at hand))

let run w ~every ~once =
  let parent = Unix.getppid () in
  let rec go reached =
    if Unix.getppid () <> parent then 0
    else
      let found = look w print_endline in
      (match found with
      | Error why when reached -> prerr_endline (Printf.sprintf "p8b: the board cannot be read, and is asked again every %.0f s: %s" every why)
      | Ok _ when not reached -> prerr_endline "p8b: the board is read again"
      | _ -> ());
      match found with Ok n when n > 0 && once -> 0 | _ -> Unix.sleepf every; go (Result.is_ok found)
  in
  if Watch_process.alone w.project ~name:w.me then begin
    Watch_process.give_up_dead_connections w.project;
    Printf.eprintf "p8b: listening for %s\n%!" (String.concat ", " w.names);
    go true
  end
  else begin
    prerr_endline ("p8b: someone already listens for " ^ w.me ^ " in this clone");
    2
  end
