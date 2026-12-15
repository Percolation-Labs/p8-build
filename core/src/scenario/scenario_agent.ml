type wait_kind = Blocked | Idle
type wait = { kind : wait_kind; on : string; since : float; until : float }
type write = { by : string; card : string; path : string; text : string; at : float }

type t = {
  name : string;
  dir : string;
  pending : Scenario.step list;
  due : float;
  offline : bool;
  gone : bool;
  opened : (string * string) list;
  waiting : (wait_kind * string * float) option;
  waits : wait list;
  refusals : int;
  first : float option;
  landed : float list;
}

let due_of ~start ~now = function [] -> now | (s : Scenario.step) :: _ -> Float.max now (start +. s.at)

let make ~name ~dir ~start steps =
  { name; dir; pending = steps; due = due_of ~start ~now:start steps; offline = false; gone = false; opened = []; waiting = None;
    waits = []; refusals = 0; first = None; landed = [] }

type command = Run of string list | Run_in_trunk of string list | Nothing

let scratch a ~card ~path = List.fold_left Filename.concat a.dir [ ".git"; "p8"; "scratch"; card; path ]
let quoted words = String.concat " " (List.map Filename.quote words)

(* Landing is what a host does with a pull request on an origin with no page for one: follow, then push main. *)
let landing p8 = [ "sh"; "-c"; quoted (p8 @ [ "follow" ]) ^ " && git push -q origin main" ]

let rewrite founding =
  [ "sh"; "-c";
    "git fetch -q origin && git checkout -q -B rewritten origin/main && git rebase -q --force-rebase " ^ Filename.quote founding
    ^ " && git push -q -f origin rewritten:main" ]

let message scenario (s : Scenario.step) = Printf.sprintf "scenario: %s, the step on line %d" scenario s.line

(* The verbs that work on files and on the trunk. *)
let on_files ~p8 ~scenario ~founding a (s : Scenario.step) me =
  let tool words = Run (p8 @ words) in
  match s.verb with
  | Write { card; path; _ } | Insert { card; path; _ } -> if List.mem (card, path) a.opened then Nothing else tool ([ "open"; card; path ] @ me)
  | Put c | Kill { during = During_put; card = c; _ } -> tool ([ "put"; c ] @ me)
  | Commit c | Kill { during = During_commit; card = c; _ } -> tool ([ "commit"; c ] @ me @ [ "-m"; message scenario s ])
  | Land -> Run (landing p8)
  | Follow -> tool [ "follow" ]
  | Rebase_trunk -> Run_in_trunk (rewrite founding)
  | Cut _ | Claim _ | Extend _ | Done _ | Sync | Step _ | Flash _ | Hand_back _ | Need _ | Stop | Offline | Online -> Nothing

(* The verbs that ask the board for a card. A cut draws one with the module and the title a card line of a scenario's
   header would give it: the first module of its surface, and its own id. *)
let on_card ~p8 (s : Scenario.step) me =
  let tool words = Run (p8 @ words) and why = [ "--why"; "scenario" ] in
  match s.verb with
  | Cut { card; surface } -> tool ([ "cut"; card ] @ me @ [ "--module"; List.hd surface; "--title"; card; "--surface"; String.concat "," surface ])
  | Claim c -> tool ([ "claim"; c ] @ me)
  | Extend { card; module_ } -> tool ([ "claim"; card; "--module"; module_ ] @ me @ why)
  | Done c -> tool ([ "done"; c ] @ me)
  | Hand_back c -> tool ([ "park"; c; "--open" ] @ me @ why)
  | Need p -> tool ([ "need"; p ] @ me @ why)
  | Write _ | Insert _ | Put _ | Commit _ | Kill _ | Land | Follow | Rebase_trunk | Sync | Step _ | Flash _ | Stop | Offline | Online -> Nothing

let command ~p8 ~scenario ~founding a (s : Scenario.step) =
  let me = [ "--agent"; a.name ] in
  let progress card note more = Run (p8 @ [ "progress"; card ] @ me @ [ "--step"; "1"; "--of"; "2"; "--note"; note ] @ more) in
  match s.verb with
  | Sync -> Run (p8 @ [ "sync" ])
  | Step { card; minutes } -> progress card "long step" [ "--minutes"; string_of_int minutes ]
  | Flash c -> progress c "alive" []
  | Stop | Offline | Online -> Nothing
  | Cut _ | Claim _ | Extend _ | Done _ | Hand_back _ | Need _ -> on_card ~p8 s me
  | Write _ | Insert _ | Put _ | Commit _ | Kill _ | Land | Follow | Rebase_trunk -> on_files ~p8 ~scenario ~founding a s me

let begin_wait a kind ~on ~now = match a.waiting with Some _ -> a | None -> { a with waiting = Some (kind, on, now) }

let end_wait a ~now =
  match a.waiting with
  | None -> a
  | Some (kind, on, since) -> { a with waiting = None; waits = { kind; on; since; until = now } :: a.waits }

let advance a ~start ~now =
  let pending = match a.pending with [] -> [] | _ :: rest -> rest in
  { a with pending; due = due_of ~start ~now pending }

let waited a kind = List.fold_left (fun acc w -> if w.kind = kind then acc +. (w.until -. w.since) else acc) 0. a.waits

let waited_on a =
  let module M = Map.Make (String) in
  let add m w = if w.kind = Blocked then M.update w.on (fun v -> Some (Option.value v ~default:0. +. (w.until -. w.since))) m else m in
  M.bindings (List.fold_left add M.empty a.waits)
