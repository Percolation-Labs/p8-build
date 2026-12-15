let ( let* ) = Result.bind
let sprintf = Printf.sprintf

(* What the board's fetches and pushes leave out, on those calls only and never in anyone's configuration. The
   settings pass through the environment to the Git a local origin runs, so its housekeeping is left out too. *)
let own = [ "-c"; "maintenance.auto=false"; "-c"; "gc.auto=0"; "-c"; "push.negotiate=false" ]
let reach (dir : string) (args : string list) : (Proc.output, Proc.failure) result = Proc.run "git" (own @ ("-C" :: dir :: args))
let says = Board_git.says
let lower = String.lowercase_ascii

(* "[remote "origin"]" opens origin's section; any other "[...]" closes it. *)
let section (line : string) : bool option =
  let l = String.trim line in
  if String.length l > 0 && l.[0] = '[' then
    let words = String.split_on_char ' ' (String.sub l 1 (String.length l - 1)) in
    Some (match List.filter (( <> ) "") words with [ r; o ] -> lower r = "remote" && o = "\"origin\"]" | _ -> false)
  else None

let url_line (line : string) : bool =
  match String.index_opt line '=' with
  | Some at -> lower (String.trim (String.sub line 0 at)) = "url" && String.trim (String.sub line (at + 1) (String.length line - at - 1)) <> ""
  | None -> false

let origin_in (config : string) : bool =
  let step (inside, found) line =
    let inside = Option.value (section line) ~default:inside in
    (inside, found || (inside && url_line line))
  in
  let _, found = List.fold_left step (false, false) (String.split_on_char '\n' config) in
  found && not (says (lower config) "insteadof")

let has_origin (dir : string) : bool =
  let offline = match Sys.getenv_opt "P8_OFFLINE" with Some s -> s <> "" | None -> false in
  let configured () =
    match Board_store.where dir with Ok w -> (try origin_in (Proc.read_file w.config) with Sys_error _ -> false) | Error _ -> false
  in
  (not offline) && (configured () || Result.is_ok (Board_git.git dir [ "remote"; "get-url"; "origin" ]))

let guard_hook ~(entry : string) : string =
  sprintf "#!/bin/sh\n# Installed by p8 guard. Refuses a push to main while delivery.pull_requests is true.\nexec python3 \"%s\" pre-push \"$@\"\n" entry

let is_lock_lost (err : string) : bool = List.exists (says err) [ "cannot lock ref"; ".lock': File exists" ]

type freshness = Once | Again
type fetched = Fetched | Unreached of string | Locked_out of string

let channels =
  [ "+refs/heads/p8-board*:" ^ Board_git.remote ^ "*"; "+refs/heads/p8-now*:" ^ Board_git.signal_remote ^ "*" ]

(* The repositories this process has fetched, so a command reads origin once unless told it moved. *)
let done_ : (string * int, unit) Hashtbl.t = Hashtbl.create 2
let tries = 10

let rec fetching (dir : string) (n : int) : fetched =
  match reach dir ([ "fetch"; "-q"; "--prune"; "origin" ] @ channels) with
  | Ok _ -> Fetched
  | Error (f : Proc.failure) ->
      let said = String.trim f.printed.Proc.err in
      if not (is_lock_lost said) then Unreached said
      else if n + 1 < tries then (Unix.sleepf (0.05 *. float_of_int (n + 1)); fetching dir (n + 1))
      else Locked_out (sprintf "origin answered, but another sync of this clone held the lock on its copy of origin's board through %d tries: %s" tries said)

let seen (dir : string) : unit = Hashtbl.replace done_ (dir, Unix.getpid ()) ()

let fetch (dir : string) (how : freshness) : fetched =
  let key = (dir, Unix.getpid ()) in
  match how with
  | Once when Hashtbl.mem done_ key -> Fetched
  | Once | Again ->
      let got = fetching dir 0 in
      if got = Fetched then Hashtbl.replace done_ key ();
      got

type pushed = Pushed | Moved

(* The guard refuses nothing on the tool's own channels, so a push of the board may leave it out; any other hook runs. *)
let leave_out_hook (dir : string) (tool : string option) : bool =
  match (tool, Board_store.where dir) with
  | Some entry, Ok w -> ( try Proc.read_file w.hook = guard_hook ~entry with Sys_error _ -> false)
  | Some _, Error _ | None, _ -> false

(* Git moves origin's copy itself where origin's branches are fetched to refs/remotes/origin; otherwise it is moved
   here, and a lock another sync holds on it this instant leaves it for the next fetch to bring. *)
let follow_remote (dir : string) (mine : string) : (pushed, string) result =
  let* seen = Board_git.tip dir Board_git.remote in
  if seen = Some mine then Ok Pushed else Result.map (fun _ -> Pushed) (Board_git.swap dir Board_git.remote ~next:mine ~was:seen)

let push_board ?(tool : string option) (dir : string) (mine : string) : (pushed, string) result =
  let hook = if leave_out_hook dir tool then [ "--no-verify" ] else [] in
  match reach dir ([ "push"; "-q" ] @ hook @ [ "origin"; Board_git.board ^ ":" ^ Board_git.board ]) with
  | Ok _ -> follow_remote dir mine
  | Error (f : Proc.failure) ->
      let said = f.printed.Proc.err in
      if List.exists (says said) [ "fetch first"; "non-fast-forward"; "stale info"; "cannot lock ref" ] then Ok Moved
      else
        let last = List.rev (List.filter (( <> ) "") (String.split_on_char '\n' said)) in
        Error ("origin did not take the board's push: " ^ match last with l :: _ -> l | [] -> "git gave no reason")
