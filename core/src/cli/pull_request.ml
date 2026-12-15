let ( let* ) = Result.bind
let sprintf = Printf.sprintf

type ask = { dir : string; name : string; title : string; body : string }

let rec parse a = function
  | [] when a.name = "" || a.title = "" || a.body = "" -> Error "say what is delivered: p8b pr <name> --title \"ADR: ...\" --body <file>"
  | [] -> Ok a
  | "--project" :: dir :: rest -> parse { a with dir } rest
  | "--title" :: title :: rest -> parse { a with title } rest
  | "--body" :: body :: rest -> parse { a with body } rest
  | word :: rest when a.name = "" && not (String.starts_with ~prefix:"--" word) -> parse { a with name = word } rest
  | word :: _ -> Error ("unknown or incomplete option " ^ word)

let sections = [ "## Context"; "## Decision"; "## Consequences"; "## Alternatives rejected" ]

(* The text after the first [mark] in [text], none when it is not there. *)
let after mark text =
  let n = String.length mark and l = String.length text in
  let rec at i = if i + n > l then None else if String.sub text i n = mark then Some (String.sub text (i + n) (l - i - n)) else at (i + 1) in
  at 0

let before mark text = match after mark text with Some rest -> String.sub text 0 (String.length text - String.length rest - String.length mark) | None -> text

let gaps body =
  let missing = List.filter (fun h -> after h body = None) sections in
  let empty = List.filter (fun h -> match after h body with Some rest -> String.trim (before "\n## " rest) = "" | None -> false) sections in
  missing @ empty

let trailer line =
  match String.index_opt line ':' with
  | Some i when i > 0 && i + 1 < String.length line && line.[i + 1] = ' ' ->
      String.for_all (fun c -> (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c = '-') (String.sub line 0 i)
  | _ -> false

(* Split on a blank line, as Python's str.split("\n\n") does. *)
let paragraphs text =
  let rec go acc rest = match after "\n\n" rest with Some tail -> go (before "\n\n" rest :: acc) tail | None -> List.rev (rest :: acc) in
  go [] text

let with_decision msg block =
  let paras = paragraphs msg in
  let last = List.nth paras (List.length paras - 1) in
  let trailers = List.length paras > 1 && List.for_all trailer (String.split_on_char '\n' last) in
  let paras = if trailers then List.filteri (fun i _ -> i < List.length paras - 1) paras @ [ block; last ] else paras @ [ block ] in
  String.concat "\n\n" paras ^ "\n"

let git (p : Project.t) args = Git.read p.root args
let lines s = List.filter (( <> ) "") (String.split_on_char '\n' s)

let rstrip_newlines s =
  let n = ref (String.length s) in
  while !n > 0 && s.[!n - 1] = '\n' do decr n done;
  String.sub s 0 !n

(* The verified commit with the decision in its message, beside main with the same tree, parents, author and time. *)
let decided p commit ~title ~body =
  let* msg = Result.map rstrip_newlines (git p [ "log"; "-1"; "--format=%B"; commit ]) in
  if after "\nDecision: " msg <> None then Ok commit
  else
    let* parents = Result.map (fun s -> List.concat_map (fun x -> [ "-p"; x ]) (String.split_on_char ' ' (String.trim s) |> List.filter (( <> ) ""))) (git p [ "log"; "-1"; "--format=%P"; commit ]) in
    let* who = git p [ "log"; "-1"; "--format=%an|%ae|%at"; commit ] in
    let* tree = git p [ "rev-parse"; commit ^ "^{tree}" ] in
    match String.split_on_char '|' (String.trim who) with
    | [ name; mail; at ] ->
        let env = [ "GIT_AUTHOR_NAME=" ^ name; "GIT_AUTHOR_EMAIL=" ^ mail; "GIT_COMMITTER_NAME=" ^ name; "GIT_COMMITTER_EMAIL=" ^ mail;
                    "GIT_AUTHOR_DATE=" ^ at ^ " +0000"; "GIT_COMMITTER_DATE=" ^ at ^ " +0000" ] in
        let message = with_decision msg (sprintf "Decision: %s\n\n%s" title (String.trim body)) in
        Result.map (fun (o : Proc.output) -> String.trim o.out)
          (Result.map_error Proc.failure_line (Proc.run "env" (env @ [ "git"; "-C"; p.root; "commit-tree"; String.trim tree ] @ parents @ [ "-m"; message ])))
    | _ -> Error ("p8b: git could not say who wrote " ^ commit)

let strip prefix s = if String.starts_with ~prefix s then Some (String.sub s (String.length prefix) (String.length s - String.length prefix)) else None
let chop suffix s = if String.ends_with ~suffix s then String.sub s 0 (String.length s - String.length suffix) else s

(* What follows the scheme and user of an origin: https://[user@], ssh://git@ or git@. *)
let host origin =
  let user s = match String.index_opt s '@' with Some i when not (String.contains (String.sub s 0 i) '/') -> String.sub s (i + 1) (String.length s - i - 1) | _ -> s in
  match strip "https://" origin with Some s -> Some (user s) | None -> (match strip "ssh://git@" origin with Some s -> Some s | None -> strip "git@" origin)

(* The owner and repository of a GitHub origin, read as host github.com [:/] path [.git] [/]. *)
let github origin =
  let path s = if String.length s > 11 && String.sub s 0 10 = "github.com" && (s.[10] = ':' || s.[10] = '/') then Some (String.sub s 11 (String.length s - 11)) else None in
  Option.bind (Option.bind (host origin) path) (fun r -> match chop ".git" (chop "/" r) with "" -> None | r -> Some r)

let next_step origin branch =
  match github origin with
  | Some repo -> sprintf "open: https://github.com/%s/compare/main...%s?expand=1" repo branch
  | _ ->
      sprintf "This origin has no page p8 knows for a pull request. Open one there if it has them, or land the branch with Git, in \
               another clone and never in this folder:\n    git fetch origin\n    git checkout -B landing origin/%s\n    git rebase origin/main\n    \
               git push origin HEAD:main\nThen p8 follow here." branch

let origin (p : Project.t) = if Board_reach.has_origin p.repo then Result.to_option (Result.map String.trim (git p [ "remote"; "get-url"; "origin" ])) else None

let deliver p branch commit =
  match origin p with
  | Some url ->
      let* _ = git p [ "push"; "-q"; "origin"; sprintf "%s:refs/heads/%s" commit branch ] in
      Ok [ "pushed " ^ branch; next_step url branch ]
  | None ->
      let* _ = git p [ "update-ref"; "refs/heads/" ^ branch; commit ] in
      Ok [ sprintf "no origin, so the branch %s was made locally" branch ]

(* The newest commit on main whose tree passed verification, and how many commits main gained since. *)
let newest_verified (p : Project.t) =
  let* events = Ground.board_events p in
  let trees = List.filter_map (fun (e : Git.event) -> if e.kind = Git.Verified then Jx.str_opt e.json "tree" else None) events in
  let* log = git p [ "log"; "--first-parent"; "-n"; "1000"; "--format=%H %T"; "HEAD" ] in
  let rows = List.mapi (fun i row -> (i, String.split_on_char ' ' row)) (lines log) in
  Ok (List.find_map (function i, [ c; t ] when List.mem t trees -> Some (c, i) | _ -> None) rows)

let stop words = Error (`Refused words)
let failed e = Error (`Failed e)
let lift r = Result.map_error (fun e -> `Failed e) r

let short c = String.sub c 0 (min 8 (String.length c))

(* The newest verified commit and the commits made since, refused when it is none or already on origin. *)
let verified_work p =
  match newest_verified p with
  | Error e -> failed e
  | Ok None -> stop "p8: this work has not been verified: no commit on main has passed p8 verify. Run p8 verify first. The trunk build is not there to catch what you could have caught."
  | Ok (Some (commit, later)) -> (
      match git p [ "branch"; "-r"; "--contains"; commit ] with
      | Error e -> failed e
      | Ok landed when String.trim landed <> "" ->
          stop (sprintf "p8: this work has not been verified. The newest verified commit, %s, is already on origin and the %d commits made since have not passed p8 verify, so there is nothing to deliver. Run p8 verify first." (short commit) later)
      | Ok _ -> Ok (commit, later))

let deliverable p a =
  if not (String.starts_with ~prefix:"ADR: " a.title) then stop "p8: a pull request title starts with 'ADR: ' and states the decision"
  else if not (Sys.file_exists a.body && not (Sys.is_directory a.body)) then
    let first = List.hd (String.split_on_char '\n' a.body) in
    stop (sprintf "p8: --body takes the file that holds the description, and there is no file %s. Nothing was delivered." (if String.length first > 80 then String.sub first 0 80 else first))
  else
    let body = Proc.read_file a.body in
    match gaps body with
    | _ :: _ as g -> stop (sprintf "p8: the description needs text under each of: %s. Missing or empty: %s" (String.concat ", " sections) (String.concat ", " g))
    | [] -> Result.map (fun (commit, later) -> (body, commit, later)) (verified_work p)

let run (p : Project.t) a =
  let* body, commit, later = deliverable p a in
  let branch = "pr/" ^ a.name in
  let* made = lift (decided p commit ~title:(String.sub a.title 5 (String.length a.title - 5)) ~body) in
  let* said = lift (deliver p branch made) in
  List.iter print_endline said;
  if later > 0 then
    Printf.printf "delivered up to %s, the newest verified commit. %d later commits wait for the next round: p8 verify, then p8 pr.\n" (short commit) later;
  let event = Event_types.Pr { name = a.name; title = a.title; branch; commit = short commit; waiting = later } in
  let say = sprintf "pull request %s: %s" a.name a.title in
  let* _ = lift (Board.record ~follow:[ State.follower ~worked:[] p ] p.repo ~project:p.schematic.name { Board.author = "p8"; body = event; say }) in
  lift (Result.map ignore (Board.sync p.repo))

let main words =
  match Result.bind (parse { dir = "."; name = ""; title = ""; body = "" } words) (fun a -> Result.map (fun p -> (p, a)) (Project.load a.dir)) with
  | Error e -> prerr_endline ("p8b: " ^ e); 2
  | Ok (p, a) -> (
      match run p a with
      | Ok () -> 0
      | Error (`Refused words) -> prerr_endline words; 1
      | Error (`Failed e) -> prerr_endline ("p8b: " ^ e); 1)
