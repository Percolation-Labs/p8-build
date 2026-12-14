(* unsaid: the idle spells not told yet, as the board stood at the commit beside them. A spell is a card and when it began. *)
type t = {
  project : Project.t;
  names : string list;
  me : string;
  mark : string;
  told : string;
  state_by : string list;
  mutable unsaid : string * (string * float) list;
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
      Ok { project; names; me; mark = ref_ "watch"; told = ref_ "idle"; state_by; unsaid = ("", []); hands = ("", []); looked = 0.; woke = 0.; unknown = [] }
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

(* The founding cards as the Python tool knows them: all up to the acceptance, then the one that cuts the first cards. *)
let founding drawn =
  let rec upto = function [] -> [] | "6-acceptance" :: _ -> [ "6-acceptance"; "7-first-cards" ] | id :: rest -> id :: upto rest in
  if List.mem "6-acceptance" drawn then upto drawn else []

let idle ~drawn (cards : Card_types.card list) =
  let held = List.concat_map (fun (c : Card_types.card) -> c.surface) (List.filter (fun (c : Card_types.card) -> c.status = Doing) cards) in
  let queued (c : Card_types.card) = List.exists (fun m -> List.mem m held) c.surface in
  let to_do name = List.exists (fun (c : Card_types.card) -> c.id = name && not (c.status = Done || c.status = Parked)) cards in
  let later = match List.filter to_do (founding drawn) with [] -> [] | _ :: later -> later in
  List.filter (fun (c : Card_types.card) -> c.status = Open && not (queued c || List.mem c.id later)) cards
  |> List.map (fun (c : Card_types.card) -> c.id)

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

(* When each of these open cards last became open: the newest commit that put the word into its file or took it out.
   A card only redrawn while it is open goes on with the same spell. The time is the event's own, because a commit
   replayed onto another board keeps that and not its hash. *)
let opened w at ids =
  let path id = Printf.sprintf "%s/cards/%s.json" w.project.schematic.name id in
  let* log = raw w ([ "log"; "--no-renames"; "--name-only"; "--pickaxe-regex"; {|-S"status": *"open"|}; "--format=%x1e%at%x1f%b%x1f"; at; "--" ] @ List.map path ids) in
  let change block =
    match String.split_on_char '\x1f' block with
    | [ at; body; files ] ->
        let t = match Git.parse_event body with Ok e when e.t > 0. -> Some e.t | _ -> float_of_string_opt at in
        List.filter_map (fun file -> Option.map (fun t -> (file, t)) t) (lines files)
    | _ -> []
  in
  let changes = List.concat_map change (String.split_on_char '\x1e' log) in
  Ok (List.filter_map (fun id -> Option.map (fun t -> (id, t)) (List.assoc_opt (path id) changes)) ids)

let told w = Result.value (Result.bind (git w [ "cat-file"; "-p"; w.told ]) Jx.parse) ~default:`Null

let unsaid_at w at =
  let drawn = List.map (fun c -> Jx.str c "id") (Jx.list w.project.schematic.raw "cards") in
  let* all = cards w at in
  match idle ~drawn all with
  | [] -> Ok []
  | ids ->
      let* spells = opened w at ids in
      let told = told w in
      Ok (List.filter (fun (id, t) -> Jx.float_opt told id <> Some t) spells)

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
  let minutes t = (now -. t) /. 60. in
  let due, later = List.partition (fun (_, t) -> minutes t > float_of_int (limit w)) (snd w.unsaid) in
  let say (id, t) =
    hand (one_line (Printf.sprintf "idle: the card %s has been open for %.0f minutes with nobody on it, past the %d of flow.card_minutes. Put an agent on it, or park it with p8 park %s."
      id (Float.trunc (minutes t)) (limit w) id)) in
  List.iter say due;
  w.unsaid <- (at, later);
  match if due = [] then Ok "" else remember w due with
  | Ok _ -> Ok (List.length due)
  | Error why -> prerr_endline ("p8b: these idle cards will be told again at the next start: " ^ why); Ok (List.length due)

(* Flashes move no board, so they are fetched when the board moved, and when a holder seems to have stopped by those known. *)
let fetch_flashes w =
  if shared w then Result.map ignore (git w [ "fetch"; "-q"; "--no-tags"; "origin"; "+refs/heads/p8-now*:refs/remotes/origin/p8-now*" ]) else Ok ()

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
  List.iter (fun h -> hand (one_line (Watch_stopped.line ~now h))) stopped;
  w.hands <- (at, List.filter (fun h -> not (List.mem h stopped)) (snd w.hands));
  let* _ = if stopped = [] then Ok "" else remember w (List.map (fun (h : Watch_stopped.hand) -> (key h, h.last)) stopped) in
  Ok (List.length stopped)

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
        after told (fun () -> idle_cards w now at hand))

(* A machine that slept wakes with a connection nobody answers, and Git would wait on it for good. What a person set is kept. *)
let give_up_dead_connections w =
  let default name value = if Sys.getenv_opt name = None then Unix.putenv name value in
  List.iter (fun (n, v) -> default n v) [ ("GIT_HTTP_LOW_SPEED_LIMIT", "1"); ("GIT_HTTP_LOW_SPEED_TIME", "30"); ("GIT_TERMINAL_PROMPT", "0") ];
  if Sys.getenv_opt "GIT_SSH" = None && Result.is_error (git w [ "config"; "core.sshCommand" ]) then
    default "GIT_SSH_COMMAND" "ssh -o BatchMode=yes -o ConnectTimeout=30 -o ServerAliveInterval=10 -o ServerAliveCountMax=3"

(* Held for as long as this process lives, so two listeners never share out the messages of one name between them. *)
let alone w =
  let dir = Filename.concat w.project.git_dir "p8" in
  Proc.mkdir_p dir;
  let file = Filename.concat dir (Printf.sprintf "watch-%s-%s.lock" w.project.schematic.name w.me) in
  let fd = Unix.openfile file [ Unix.O_RDWR; Unix.O_CREAT; Unix.O_CLOEXEC ] 0o644 in
  match Unix.lockf fd Unix.F_TLOCK 0 with () -> true | exception Unix.Unix_error ((Unix.EAGAIN | Unix.EACCES), _, _) -> false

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
  if alone w then begin
    give_up_dead_connections w;
    Printf.eprintf "p8b: listening for %s\n%!" (String.concat ", " w.names);
    go true
  end
  else begin
    prerr_endline ("p8b: someone already listens for " ^ w.me ^ " in this clone");
    2
  end
