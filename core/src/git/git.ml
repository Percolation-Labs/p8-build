type commit = { sha : string; author : string; time : float; message : string }
type kind =
  | Claim | Done | Commit | Need | Take | Occupied | Test | Check | Unowned_dirty | Open | Setting | Pr | Break_found
  | Follow | Decision | Note | Steer | Progress | Parked | Handed_back | Taken_back | Extend | Rebox | Verified | Retro
  | Put | Put_refused | In_place | Accepted | Seen
  | Other of string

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

let ( let* ) = Result.bind
let git dir args : (Proc.output, Proc.failure) result = Proc.run "git" ("-C" :: dir :: args)

let one_line dir args =
  match git dir args with
  | Ok printed -> Ok (String.trim printed.Proc.out)
  | Error (f : Proc.failure) -> Error (String.trim f.printed.Proc.err)

let toplevel dir = one_line dir [ "rev-parse"; "--show-toplevel" ]
let git_dir dir = one_line dir [ "rev-parse"; "--absolute-git-dir" ]

type place = { top : string; git_dir : string }

type paths = { objects : string; hook : string; config : string; common : string }

let known : (string, paths) Hashtbl.t = Hashtbl.create 4
let paths top = Hashtbl.find_opt known top

(* One start of Git finds the project and where its repository keeps objects, the push hook and its config, which the
   board's writer would otherwise ask a second Git for. *)
let place dir =
  let* all = one_line dir [ "rev-parse"; "--show-toplevel"; "--absolute-git-dir"; "--git-path"; "objects"; "--git-path"; "hooks/pre-push"; "--git-path"; "config"; "--git-common-dir" ] in
  let from = if Filename.is_relative dir then Filename.concat (Sys.getcwd ()) dir else dir in
  let whole p = if Filename.is_relative p then Filename.concat from p else p in
  match String.split_on_char '\n' all with
  | [ top; git_dir; objects; hook; config; common ] ->
      Hashtbl.replace known top { objects = whole objects; hook = whole hook; config = whole config; common = whole common };
      Ok { top; git_dir }
  | _ -> Error ("git rev-parse --show-toplevel --absolute-git-dir in " ^ dir ^ " gave not six lines: " ^ all)
let log_format = "--format=%H%x1f%an%x1f%at%x1f%B%x1e"

(* Each commit is a record ended by \x1e, its four fields split by \x1f; what follows the last record is only a newline. *)
let parse_log out =
  let record r =
    match String.split_on_char '\x1f' r with
    | _ when String.trim r = "" -> Ok None
    | [ sha; author; time; message ] -> (
        match float_of_string_opt time with
        | Some time -> Ok (Some { sha = String.trim sha; author; time; message })
        | None -> Error (Printf.sprintf "commit %s in the log has no time it can read: %S" (String.trim sha) time))
    | _ -> Error ("a record of the log is not hash, author, time and message: " ^ String.trim r)
  in
  let add r acc = let* c = record r in let* rest = acc in Ok (match c with Some c -> c :: rest | None -> rest) in
  List.fold_right add (String.split_on_char '\x1e' out) (Ok [])

(* What a run of Git that failed says, so an error names what was attempted and what came back. *)
let failed dir args (f : Proc.failure) =
  Printf.sprintf "git %s in %s failed (%s): %s" (String.concat " " args) dir (Proc.ending_line f.ending)
    (String.trim f.printed.Proc.err)

let read dir args =
  match git dir args with Ok printed -> Ok printed.Proc.out | Error f -> Error (failed dir args f)

(* [rev-parse -q --verify] exits 1, and says nothing, when no object has the name; any other failure is Git's. *)
let lookup ?(how = []) dir rev =
  let args = [ "rev-parse"; "-q"; "--verify" ] @ how @ [ rev ] in
  match git dir args with
  | Ok printed -> Ok (Some (String.trim printed.Proc.out))
  | Error { Proc.ending = Proc.Exited 1; printed; _ } when String.trim printed.Proc.err = "" -> Ok None
  | Error f -> Error (failed dir args f)

let head dir = lookup ~how:[ "--short" ] dir "HEAD"
let log dir rev = Result.bind (read dir [ "log"; "--reverse"; log_format; rev ]) parse_log

(* A repository with no commit yet has an empty history; one whose history Git cannot read is an error. *)
let from_head dir f = match lookup dir "HEAD" with Ok None -> Ok [] | Ok (Some _) -> f () | Error e -> Error e
let trunk dir = from_head dir (fun () -> log dir "HEAD")
let clauses dir = Result.map (fun trunk -> Clause.of_commits (List.map (fun c -> (c.sha, c.message)) trunk)) (trunk dir)

(* A path names a project when it is a .p8/schematic.json; the project's folder is two levels up. *)
let roots_of_listing out =
  let root file =
    if Filename.basename file <> "schematic.json" || Filename.basename (Filename.dirname file) <> ".p8" then None
    else match Filename.dirname (Filename.dirname file) with "." -> Some "" | r -> Some r
  in
  List.sort_uniq compare (List.filter_map root (String.split_on_char '\n' out))

let lookup_ref dir name =
  let rec first = function
    | [] -> Ok None
    | r :: rest -> ( match lookup dir r with Ok (Some _) -> Ok (Some r) | Ok None -> first rest | Error e -> Error e)
  in
  first [ "refs/heads/" ^ name; "refs/remotes/origin/" ^ name ]

(* Git answers alike, with exit 1 and no word, when nothing has the name and when the commit it names cannot be read.
   So a name that gave no commit is asked for again as it stands: if it names an object, reading that object says why. *)
let resolve dir rev =
  let unread e = Printf.sprintf "%s cannot be read as a commit: %s" rev e in
  let* commit = lookup dir (rev ^ "^{commit}") in
  if commit <> None then Ok commit
  else
    let* named = lookup dir rev in
    match named with
    | None -> Ok None
    | Some sha -> Result.bind (Result.map_error unread (read dir [ "rev-list"; "--no-walk"; sha ])) (fun _ -> Error (unread "it names another kind of object"))

let tip dir name =
  let* found = lookup_ref dir name in
  match found with None -> Ok None | Some r -> resolve dir r

(* Exit 1 is no only when Git said nothing: some versions also end with 1 after a commit on the way could not be read. *)
let is_ancestor dir ~of_ rev =
  let args = [ "merge-base"; "--is-ancestor"; rev; of_ ] in
  match git dir args with
  | Ok _ -> Ok true
  | Error { Proc.ending = Proc.Exited 1; printed; _ } when String.trim printed.Proc.err = "" -> Ok false
  | Error f -> Error (failed dir args f)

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
    (* A batch Git could not run read no object, so every path asked for is unreadable rather than absent. *)
    match Proc.run ~stdin:asked "git" [ "-C"; dir; "cat-file"; "--batch" ] with
    | Ok printed -> parse_batch printed.Proc.out
    | Error _ -> List.map (fun _ -> None) paths

(* A card file the board holds that is not JSON is an error that names it, never a card that is not there. *)
let card_of path = function
  | None -> Error (Printf.sprintf "the board's %s could not be read" path)
  | Some text -> Result.map_error (fun m -> Printf.sprintf "the board's %s is not JSON: %s" path m) (Jx.parse text)

let read_board_cards dir ~project =
  let* board = lookup_ref dir "p8-board" in
  match board with
  | None -> Ok []
  | Some r ->
      let* listing = read dir [ "ls-tree"; "--full-tree"; "--name-only"; r; project ^ "/cards/" ] in
      let paths = List.sort compare (List.filter (fun p -> Filename.check_suffix p ".json") (String.split_on_char '\n' listing)) in
      let blobs = blobs_at dir ~rev:r paths in
      if List.length blobs <> List.length paths then Error ("git cat-file --batch was cut short reading the board's cards in " ^ dir)
      else List.fold_right2 (fun path blob acc -> let* card = card_of path blob in let* rest = acc in Ok (card :: rest)) paths blobs (Ok [])

(* The event is the last line that begins a JSON object. The words above it are a person's, of any number of lines. *)
let parse_event message : (event, string) result =
  match List.find_opt (fun l -> l <> "" && l.[0] = '{') (List.rev (String.split_on_char '\n' message)) with
  | Some line -> (
      match Jx.parse line with
      | Error m -> Error ("its event is not JSON: " ^ m)
      | Ok json -> (
          match (Jx.str_opt json "kind", Jx.float_opt json "t") with
          | None, _ -> Error ("an event with no kind: " ^ line)
          | _, None -> Error ("an event with no time: " ^ line)
          | Some word, Some t ->
              Ok { t; kind = kind_of_string word; agent = Jx.str_opt json "agent"; card = Jx.str_opt json "card"; json }))
  | None -> Error "no line of it begins a JSON object"

let events_of ~project commits =
  List.filter_map (fun c -> Result.to_option (parse_event c.message)) commits
  |> List.filter (fun (e : event) -> Jx.str_opt e.json "project" = Some project)

let read_events ?(branch = "p8-board") dir ~project =
  let* found = lookup_ref dir branch in
  match found with None -> Ok [] | Some r -> Result.map (events_of ~project) (log dir r)

let events_at dir ~project tip = Result.map (events_of ~project) (log dir tip)
let events_since dir ~project ~since rev = Result.map (events_of ~project) (log dir (since ^ ".." ^ rev))

let strays_since dir ~since rev =
  let stray c = match parse_event c.message with Ok _ -> None | Error why -> Some (c, why) in
  Result.map (List.filter_map stray) (log dir (since ^ ".." ^ rev))
