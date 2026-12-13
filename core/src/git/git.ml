type commit = { sha : string; author : string; time : float; message : string }
type kind =
  | Claim | Done | Commit | Need | Take | Occupied | Test | Check | Unowned_dirty | Open | Setting | Pr | Break_found
  | Follow | Decision | Note | Steer | Progress | Parked | Handed_back | Taken_back | Extend | Rebox | Verified | Retro
  | Put | Put_refused | In_place | Accepted | Seen
  | Other of string

type loose_event = { t : float; kind : string; agent : string option; card : string option; json : Jx.t }
type event = { t : float; kind : kind; agent : string option; card : string option; json : Jx.t }

(* The one table a recorded word becomes a kind by, and a kind its word again. A match of thirty cases would be
   checked for every case by the compiler, but it is past the cap on branches; GIT-5 checks every kind against this. *)
let words =
  [ (Claim, "claim"); (Done, "done"); (Commit, "commit"); (Need, "need"); (Take, "take"); (Occupied, "occupied");
    (Test, "test"); (Check, "check"); (Unowned_dirty, "unowned_dirty"); (Open, "open"); (Setting, "setting"); (Pr, "pr");
    (Break_found, "break_found"); (Follow, "follow"); (Decision, "decision"); (Note, "note"); (Steer, "steer");
    (Progress, "progress"); (Parked, "parked"); (Handed_back, "handed_back"); (Taken_back, "taken_back");
    (Extend, "extend"); (Rebox, "rebox"); (Verified, "verified"); (Retro, "retro"); (Put, "put");
    (Put_refused, "put_refused"); (In_place, "in_place"); (Accepted, "accepted"); (Seen, "seen") ]

module By_word = Map.Make (String)
module By_kind = Map.Make (struct type t = kind let compare = compare end)

let by_word = By_word.of_seq (List.to_seq (List.map (fun (k, w) -> (w, k)) words))
let by_kind = By_kind.of_seq (List.to_seq words)
let kinds = List.map fst words
let kind_of_string word = Option.value (By_word.find_opt word by_word) ~default:(Other word)
let kind_name = function Other word -> word | known -> By_kind.find known by_kind

let git dir args = Proc.run "git" ("-C" :: dir :: args)

let one_line dir args =
  let r = git dir args in
  if r.code = 0 then Ok (String.trim r.out) else Error (String.trim r.err)

let toplevel dir = one_line dir [ "rev-parse"; "--show-toplevel" ]
let git_dir dir = one_line dir [ "rev-parse"; "--absolute-git-dir" ]
let head dir = Result.to_option (one_line dir [ "rev-parse"; "--short"; "HEAD" ])
let log_format = "--format=%H%x1f%an%x1f%at%x1f%B%x1e"

let parse_log out =
  let record r =
    match String.split_on_char '\x1f' r with
    | [ sha; author; time; message ] ->
        Some { sha = String.trim sha; author; time = Option.value (float_of_string_opt time) ~default:0.; message }
    | _ -> None
  in
  List.filter_map record (String.split_on_char '\x1e' out)

let log dir rev =
  let r = git dir [ "log"; "--reverse"; log_format; rev ] in
  if r.code = 0 then parse_log r.out else []

let trunk dir = log dir "HEAD"
let clauses dir = Clause.of_commits (List.map (fun c -> (c.sha, c.message)) (trunk dir))

(* A path names a project when it is a .p8/schematic.json; the project's folder is two levels up. *)
let roots_of_listing out =
  let root file =
    if Filename.basename file <> "schematic.json" || Filename.basename (Filename.dirname file) <> ".p8" then None
    else match Filename.dirname (Filename.dirname file) with "." -> Some "" | r -> Some r
  in
  List.sort_uniq compare (List.filter_map root (String.split_on_char '\n' out))

let project_roots dir = roots_of_listing (git dir [ "ls-files"; ".p8/schematic.json"; "*/.p8/schematic.json" ]).out

let parse_touched out =
  let commit block =
    match List.filter (( <> ) "") (List.map String.trim (String.split_on_char '\n' block)) with
    | sha :: files -> Some (sha, files)
    | [] -> None
  in
  List.filter_map commit (String.split_on_char '\x1e' out)

let touched dir = parse_touched (git dir [ "log"; "--name-only"; "--format=%x1e%H" ]).out

let find_ref dir name =
  let exists r = (git dir [ "rev-parse"; "-q"; "--verify"; r ]).code = 0 in
  List.find_opt exists [ "refs/heads/" ^ name; "refs/remotes/origin/" ^ name ]

let file_at dir ~rev ~path =
  let r = git dir [ "show"; rev ^ ":" ^ (if String.length path > 0 && path.[0] = '/' then path else "./" ^ path) ] in
  if r.code = 0 then Some r.out else None

let resolve dir rev = Result.to_option (one_line dir [ "rev-parse"; "-q"; "--verify"; rev ^ "^{commit}" ])
let board_ref dir = find_ref dir "p8-board"

(* [git cat-file --batch] answers each name on its input with a header line, <hash> <kind> <size>, then that many
   bytes of the object and a newline. A name it cannot read is answered with one line that carries no size. An
   answer cut short ends the reading, because nothing after it can be trusted to start where a header should. *)
let parse_batch out =
  let n = String.length out in
  let rec go i acc =
    match String.index_from_opt out i '\n' with
    | None -> List.rev acc
    | Some j -> (
        match String.split_on_char ' ' (String.sub out i (j - i)) with
        | [ _; _; size ] when int_of_string_opt size <> None ->
            let size = int_of_string size in
            if j + 1 + size > n then List.rev acc else go (j + 2 + size) (Some (String.sub out (j + 1) size) :: acc)
        | _ -> go (j + 1) (None :: acc))
  in
  go 0 []

(* One process reads every object asked for, so reading the board costs the same at one card as at four hundred. *)
let blobs_at dir ~rev paths =
  if paths = [] then []
  else
    let asked = String.concat "" (List.map (fun p -> rev ^ ":" ^ p ^ "\n") paths) in
    parse_batch (Proc.run ~stdin:asked "git" [ "-C"; dir; "cat-file"; "--batch" ]).out

let board_cards dir ~project =
  match board_ref dir with
  | None -> []
  | Some r ->
      let listing = git dir [ "ls-tree"; "--full-tree"; "--name-only"; r; project ^ "/cards/" ] in
      let paths = List.filter (fun p -> Filename.check_suffix p ".json") (String.split_on_char '\n' listing.out) in
      let read = function Some text -> Result.to_option (Jx.parse text) | None -> None in
      List.filter_map read (blobs_at dir ~rev:r (List.sort compare paths))

let parse_event body : (event, string) result =
  match String.split_on_char '\n' (String.trim body) with
  | first :: _ when first <> "" && first.[0] = '{' -> (
      match Jx.parse first with
      | Error m -> Error ("the body's first line is not JSON: " ^ m)
      | Ok json -> (
          match (Jx.str_opt json "kind", Jx.float_opt json "t") with
          | None, _ -> Error ("an event with no kind: " ^ first)
          | _, None -> Error ("an event with no time: " ^ first)
          | Some word, Some t ->
              Ok { t; kind = kind_of_string word; agent = Jx.str_opt json "agent"; card = Jx.str_opt json "card"; json }))
  | _ -> Error "the body does not start with a JSON object"

let event_of_body body : loose_event option =
  let loose (e : event) : loose_event = { t = e.t; kind = kind_name e.kind; agent = e.agent; card = e.card; json = e.json } in
  Result.to_option (Result.map loose (parse_event body))

(* The body is the message after the subject line and the blank line under it. *)
let body_of message =
  match String.index_opt message '\n' with
  | Some i -> String.sub message (i + 1) (String.length message - i - 1)
  | None -> ""

let events_of ~project commits =
  List.filter_map (fun c -> Result.to_option (parse_event (body_of c.message))) commits
  |> List.filter (fun (e : event) -> Jx.str_opt e.json "project" = Some project)

let events ?(branch = "p8-board") dir ~project =
  match find_ref dir branch with None -> [] | Some r -> events_of ~project (log dir r)

let events_since dir ~project ~since rev =
  let r = git dir [ "log"; "--reverse"; log_format; since ^ ".." ^ rev ] in
  if r.code = 0 then Ok (events_of ~project (parse_log r.out)) else Error (String.trim r.err)
