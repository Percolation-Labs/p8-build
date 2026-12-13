(* unsaid: the idle spells not told yet, as the board stood at the commit beside them. A spell is a card and when it began. *)
type t = { project : Project.t; names : string list; me : string; mark : string; told : string; mutable unsaid : string * (string * float) list }

let ( let* ) = Result.bind
let board = "refs/heads/p8-board"

let start (project : Project.t) ~names =
  let names = List.filter (( <> ) "") (List.map String.trim (String.split_on_char ',' names)) in
  let plain = String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' -> true | _ -> false) in
  match names with
  | me :: _ when List.for_all plain names ->
      let ref_ kind = Printf.sprintf "refs/p8/%s/%s/%s" kind project.schematic.name me in
      Ok { project; names; me; mark = ref_ "watch"; told = ref_ "idle"; unsaid = ("", []) }
  | _ -> Error "say who listens: --for <name>[,<name>...], in letters, digits, - and _"

let wanted names (e : Git.event) =
  let to_ = Jx.str e.json "to" and from = Option.value e.agent ~default:"" in
  let spoken = match e.kind with Git.Note | Git.Steer | Git.Need -> true | _ -> false in
  let stray = List.mem "coordinator" names && spoken && (from = "supervisor" || (to_ = "" && e.kind <> Git.Need)) in
  e.kind <> Git.Seen && (not (List.mem from names)) && (to_ = "all" || List.mem to_ names || stray)

let one_line = String.map (fun c -> if Char.code c < 32 || Char.code c = 127 then ' ' else c)

let text (e : Git.event) =
  let said = List.find_map (Jx.str_opt e.json) [ "text"; "why"; "what" ] in
  one_line (Option.value said ~default:(Jx.to_line e.json))

let line (e : Git.event) =
  let at = Unix.gmtime e.t and or_dash = Option.value ~default:"-" in
  Printf.sprintf "%02d:%02d:%02d %s from %s to %s%s: %s" at.tm_hour at.tm_min at.tm_sec (Git.kind_name e.kind) (or_dash e.agent)
    (Jx.str ~default:"nobody by name" e.json "to")
    (match e.card with Some c -> " on " ^ c | None -> "") (text e)

let raw ?stdin w args =
  let r = Proc.run ?stdin "git" ("-C" :: w.project.repo :: args) in
  if r.code = 0 then Ok r.out else Error (String.trim (if r.err = "" then "git " ^ List.hd args ^ " failed" else r.err))

let git ?stdin w args = Result.map String.trim (raw ?stdin w args)

(* An empty P8_OFFLINE counts as not set, as it does in the Python tool. *)
let shared w = Option.value (Sys.getenv_opt "P8_OFFLINE") ~default:"" = "" && Result.is_ok (git w [ "remote"; "get-url"; "origin" ])

(* Where the board is now: on origin, or here in a project that has none. None when there is no board yet. *)
let tip w =
  if shared w then
    let* said = git w [ "ls-remote"; "origin"; board ] in
    Ok (match String.split_on_char '\t' said with sha :: _ :: _ -> Some sha | _ -> None)
  else Ok (Git.resolve w.project.repo board)

let have w sha = if Git.resolve w.project.repo sha <> None then Ok "" else git w [ "fetch"; "-q"; "--no-tags"; "origin"; board ]

(* A receipt is a commit with the tree of the board as it is, so it can undo nothing. The push moves the board only
   from the commit it was made on. If someone else was first, it is made again on theirs. *)
let rec receipt ?(tries = 5) w (e : Git.event) =
  let said = Printf.sprintf "%s has your message: %s" w.me (let t = text e in if String.length t > 60 then String.sub t 0 60 ^ "..." else t) in
  let name = w.project.schematic.name in
  let json = `Assoc [ ("agent", `String w.me); ("kind", `String "seen"); ("project", `String name); ("t", `Float (Float.round (Unix.gettimeofday ())));
                      ("text", `String said); ("to", `String (Option.value e.agent ~default:"all")) ] in
  let* at = tip w in
  let* at = Option.to_result ~none:"the board is gone" at in
  let* _ = have w at in
  let* made = git w [ "-c"; "user.name=" ^ w.me; "-c"; "user.email=" ^ w.me ^ "@p8.local"; "commit-tree"; at ^ "^{tree}"; "-p"; at;
                      "-m"; Printf.sprintf "%s: %s: %s" name w.me said; "-m"; Jx.to_line json ] in
  match if shared w then git w [ "push"; "-q"; "origin"; made ^ ":" ^ board ] else git w [ "update-ref"; board; made; at ] with
  | Ok _ -> Ok ()
  | Error _ when tries > 1 -> receipt ~tries:(tries - 1) w e
  | Error why -> Error why

let messages w now hand =
  match Git.resolve w.project.repo w.mark with
  | Some last when now = last -> Ok 0
  | last ->
      let* _ = have w now in
      let* found = match last with None -> Ok [] | Some last -> Git.events_since w.project.repo ~project:w.project.schematic.name ~since:last now in
      let mine = List.filter (wanted w.names) found in
      List.iter (fun e -> hand (line e)) mine;
      let* _ = git w [ "update-ref"; w.mark; now ] in
      let unsaid e = match receipt w e with Ok () -> () | Error why -> prerr_endline ("p8b: no receipt was written: " ^ why) in
      List.iter unsaid mine;
      Ok (List.length mine)

(* The founding cards as the Python tool knows them: all up to the acceptance, then the one that cuts the first cards. *)
let founding drawn =
  let rec upto = function [] -> [] | "6-acceptance" :: _ -> [ "6-acceptance"; "7-first-cards" ] | id :: rest -> id :: upto rest in
  if List.mem "6-acceptance" drawn then upto drawn else []

let idle ~drawn cards =
  let id c = Jx.str c "id" and is status c = Jx.str c "status" = status in
  let held = List.concat_map (fun c -> Jx.strings c "surface") (List.filter (is "doing") cards) in
  let queued c = List.exists (fun m -> List.mem m held) (Jx.strings c "surface") in
  let to_do name = List.exists (fun c -> id c = name && not (is "done" c || is "parked" c)) cards in
  let later = match List.filter to_do (founding drawn) with [] -> [] | _ :: later -> later in
  List.filter (fun c -> is "open" c && not (queued c || List.mem (id c) later)) cards |> List.map id

let lines text = List.filter (( <> ) "") (String.split_on_char '\n' text)

(* Read at the commit origin has, because the board of this clone can be behind it. One Git process reads every card. *)
let cards w at =
  let* listed = git w [ "ls-tree"; "--full-tree"; "--name-only"; at; w.project.schematic.name ^ "/cards/" ] in
  let asked = List.map (fun path -> at ^ ":" ^ path ^ "\n") (lines listed) in
  let* said = raw ~stdin:(String.concat "" asked) w [ "cat-file"; "--batch" ] in
  Ok (List.filter_map (fun text -> Option.bind text (fun t -> Result.to_option (Jx.parse t))) (Git.parse_batch said))

(* When each of these open cards last became open: the newest commit that put the word into its file or took it out.
   A card only redrawn while it is open goes on with the same spell. The time is the event's own, because a commit
   replayed onto another board keeps that and not its hash. *)
let opened w at ids =
  let path id = Printf.sprintf "%s/cards/%s.json" w.project.schematic.name id in
  let* log = raw w ([ "log"; "--no-renames"; "--name-only"; "--pickaxe-regex"; {|-S"status": *"open"|}; "--format=%x1e%at%x1f%b%x1f"; at; "--" ] @ List.map path ids) in
  let change block =
    match String.split_on_char '\x1f' block with
    | [ at; body; files ] ->
        let t = match Git.event_of_body body with Some e when e.t > 0. -> Some e.t | _ -> float_of_string_opt at in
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
let limit w =
  match Jx.int_opt (Jx.field w.project.config.raw_config "flow") "card_minutes" with Some n when n > 0 -> n | _ -> 10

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

let look ?(now = Unix.gettimeofday ()) w hand =
  let* at = tip w in
  match at with
  | None -> Ok 0
  | Some at -> (
      let* heard = messages w at hand in
      if not (List.mem "coordinator" w.names) then Ok heard
      else match idle_cards w now at hand with Ok n -> Ok (heard + n) | Error _ when heard > 0 -> Ok heard | Error why -> Error why)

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
