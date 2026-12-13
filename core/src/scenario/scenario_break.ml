type t = One_holder | Recorded | Lost_work | Stolen_lease | Stale_decision

module W = Scenario_world

let ( let* ) = Result.bind
let all = [ One_holder; Recorded; Lost_work; Stolen_lease; Stale_decision ]

let name = function
  | One_holder -> "one-holder"
  | Recorded -> "recorded"
  | Lost_work -> "lost-work"
  | Stolen_lease -> "stolen-lease"
  | Stale_decision -> "stale-decision"

let invariant = function
  | One_holder -> "one holder"
  | Recorded -> "recorded"
  | Lost_work -> "no lost work"
  | Stolen_lease -> "no stolen live lease"
  | Stale_decision -> "no stale decision"

let of_name n =
  match List.find_opt (fun b -> name b = n) all with
  | Some b -> Ok b
  | None -> Error (Printf.sprintf "--break takes one of %s, not %s" (String.concat ", " (List.map name all)) n)

let sh (w : W.t) dir script = Result.map ignore (W.run_in w ~dir [ "sh"; "-c"; script ])
let q = Filename.quote

(* One commit on origin's board, made by hand in the harness's clone: the files given, and the event as its body. *)
let board_commit (w : W.t) ~files ~event =
  let writes = List.map (fun (p, text) -> Printf.sprintf "mkdir -p %s && printf %%s %s > %s" (q (Filename.dirname p)) (q text) (q p)) files in
  sh w w.trunk
    (String.concat " && "
       ([ "git fetch -q origin p8-board"; "git checkout -q --detach FETCH_HEAD" ] @ writes
       @ [ "git add -A"; Printf.sprintf "git commit -q --allow-empty -m %s" (q ("broken on purpose\n\n" ^ event)); "git push -q origin HEAD:p8-board" ]))

let card_text id m owner =
  Printf.sprintf {|{"id": %S, "module": %S, "owner": %S, "status": "doing", "surface": [%S], "files": ["m/x.py"], "contract": [%S], "title": "broken"}|} id m owner m m

let event fields = Printf.sprintf {|{%s, "project": "project", "t": %.3f}|} fields (Unix.gettimeofday ())

let first_entry (run : Scenario_run.t) = match run.entries with e :: _ -> Ok e | [] -> Error "the run has no step to break"

let one_holder (w : W.t) =
  let p id = Printf.sprintf "%s/cards/%s.json" w.project id in
  board_commit w ~files:[ (p "broken-a", card_text "broken-a" "m" "Mallory"); (p "broken-b", card_text "broken-b" "m" "Trent") ]
    ~event:(event {|"kind": "note", "agent": "Mallory", "text": "two holders"|})

let recorded (w : W.t) =
  sh w w.trunk
    "git fetch -q origin && git checkout -q --detach origin/main && echo broken > broken.txt && git add broken.txt && git commit -q -m unrecorded && git push -q origin HEAD:main"

(* Every ref, reflog, object, scratch copy and working file that held the work is destroyed. *)
let lost_work (w : W.t) =
  let wipe = "git reflog expire --expire=now --all && git gc -q --prune=now" in
  let* () = sh w w.trunk (Printf.sprintf "git push -q -f origin %s:main" (q w.founding)) in
  let* () = sh w w.origin wipe in
  let clean (_, dir) =
    sh w dir
      (Printf.sprintf "rm -rf .git/p8/scratch && git checkout -q --detach %s && for r in $(git for-each-ref --format='%%(refname)'); do git update-ref -d $r; done && git checkout -q -B main %s && git reset -q --hard && git clean -qfdx && %s"
         (q w.founding) (q w.founding) wipe)
  in
  List.fold_left (fun acc c -> Result.bind acc (fun () -> clean c)) (Ok ()) ((("harness", w.trunk)) :: w.clones)

let stolen (w : W.t) run =
  let* e = first_entry run in
  board_commit w ~files:[]
    ~event:(Printf.sprintf {|{"kind": "handed_back", "agent": "Mallory", "by": "Mallory", "held_by": %S, "card": "c-taken", "why": "broken", "project": "project", "t": %.3f}|}
              e.agent (e.started +. 0.001))

let stale (w : W.t) (run : Scenario_run.t) =
  let granted (e : Scenario_run.entry) = Option.map (fun c -> (e, c)) (if e.outcome = Scenario_verdict.Ok_ then Scenario.claimed e.verb else None) in
  match List.find_map granted run.entries with
  | None -> Error "the run has no claim that succeeded"
  | Some (e, card) ->
      sh w w.origin
        (Printf.sprintf "c=$(git log --format=%%H --grep=%s p8-board | tail -1) && git update-ref refs/heads/p8-board $c^"
           (q (Printf.sprintf "\"agent\": \"%s\", \"card\": \"%s\", \"kind\": \"claim\"" e.agent card)))

let apply w run = function
  | One_holder -> one_holder w
  | Recorded -> recorded w
  | Lost_work -> lost_work w
  | Stolen_lease -> stolen w run
  | Stale_decision -> stale w run
