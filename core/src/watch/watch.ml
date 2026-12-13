type t = { project : Project.t; names : string list; me : string; mark : string }

let ( let* ) = Result.bind
let board = "refs/heads/p8-board"

let start (project : Project.t) ~names =
  let names = List.filter (( <> ) "") (List.map String.trim (String.split_on_char ',' names)) in
  let plain = String.for_all (function 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' -> true | _ -> false) in
  match names with
  | me :: _ when List.for_all plain names -> Ok { project; names; me; mark = Printf.sprintf "refs/p8/watch/%s/%s" project.schematic.name me }
  | _ -> Error "say who listens: --for <name>[,<name>...], in letters, digits, - and _"

let wanted names (e : Git.event) =
  let to_ = Jx.str e.json "to" and from = Option.value e.agent ~default:"" in
  let spoken = List.mem e.kind [ "note"; "steer"; "need" ] in
  let stray = List.mem "coordinator" names && spoken && (from = "supervisor" || (to_ = "" && e.kind <> "need")) in
  e.kind <> "seen" && (not (List.mem from names)) && (to_ = "all" || List.mem to_ names || stray)

let text (e : Git.event) =
  let said = List.find_map (Jx.str_opt e.json) [ "text"; "why"; "what" ] in
  String.map (fun c -> if Char.code c < 32 || Char.code c = 127 then ' ' else c) (Option.value said ~default:(Jx.to_line e.json))

let line (e : Git.event) =
  let at = Unix.gmtime e.t and or_dash = Option.value ~default:"-" in
  Printf.sprintf "%02d:%02d:%02d %s from %s to %s%s: %s" at.tm_hour at.tm_min at.tm_sec e.kind (or_dash e.agent)
    (Jx.str ~default:"nobody by name" e.json "to")
    (match e.card with Some c -> " on " ^ c | None -> "") (text e)

let git w args =
  let r = Git.git w.project.repo args in
  if r.code = 0 then Ok (String.trim r.out) else Error (String.trim (if r.err = "" then "git " ^ List.hd args ^ " failed" else r.err))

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

let look w hand =
  let* now = tip w in
  match (now, Git.resolve w.project.repo w.mark) with
  | None, _ -> Ok 0
  | Some now, Some last when now = last -> Ok 0
  | Some now, last ->
      let* _ = have w now in
      let* found = match last with None -> Ok [] | Some last -> Git.events_since w.project.repo ~project:w.project.schematic.name ~since:last now in
      let mine = List.filter (wanted w.names) found in
      List.iter (fun e -> hand (line e)) mine;
      let* _ = git w [ "update-ref"; w.mark; now ] in
      let unsaid e = match receipt w e with Ok () -> () | Error why -> prerr_endline ("p8b: no receipt was written: " ^ why) in
      List.iter unsaid mine;
      Ok (List.length mine)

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
