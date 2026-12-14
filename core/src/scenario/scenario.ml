type killed = During_put | During_commit

type verb =
  | Cut of { card : string; surface : string list }
  | Claim of string
  | Extend of { card : string; module_ : string }
  | Write of { card : string; path : string; text : string }
  | Insert of { card : string; path : string; after : string; text : string }
  | Put of string
  | Commit of string
  | Done of string
  | Land
  | Follow
  | Sync
  | Step of { card : string; minutes : int }
  | Flash of string
  | Hand_back of string
  | Need of string
  | Stop
  | Kill of { during : killed; card : string; after_ms : int }
  | Offline
  | Online
  | Rebase_trunk

type step = { at : float; agent : string; verb : verb; line : int }
type card = { id : string; surface : string list }

type expectation =
  | Landed of { agent : string; commits : int }
  | Trunk_holds of { path : string; text : string }
  | Trunk_green
  | Never_refused of string
  | Refused_at_most of { agent : string; times : int }
  | Blocked_at_most of { agent : string; seconds : float }
  | Redone_at_most of { agent : string; commits : int }

type tier = Push | Trunk | Nightly
type clock = Virtual | Real

type derived = { path : string; command : string }

type t = {
  id : string;
  title : string;
  tier : tier;
  clock : clock;
  modules : string list;
  arrows : (string * string) list;
  derived : derived list;
  settings : (string * string) list;
  cards : card list;
  files : (string * string) list;
  steps : step list;
  expects : expectation list;
}

module Texts = Map.Make (String)

let ( let* ) = Result.bind

(* A line of words, or a text block already read whole. *)
type item = Words of int * string list | Block of int * string * string

let words line =
  let line = match String.index_opt line '#' with Some i -> String.sub line 0 i | None -> line in
  List.filter (( <> ) "") (String.split_on_char ' ' (String.trim line))

let rec blocks n acc = function
  | [] -> Ok (List.rev acc)
  | line :: rest -> (
      match words line with
      | [ "text"; name ] -> body n name [] acc rest
      | [] -> blocks (n + 1) acc rest
      | ws -> blocks (n + 1) (Words (n, ws) :: acc) rest)

and body n name lines acc = function
  | [] -> Error (Printf.sprintf "line %d: the text %s has no line end" n name)
  | line :: rest when String.trim line = "end" ->
      let text = String.concat "\n" (List.rev lines) ^ "\n" in
      blocks (n + List.length lines + 2) (Block (n, name, text) :: acc) rest
  | line :: rest -> body n name (line :: lines) acc rest

let time n w =
  let minutes = String.length w > 1 && w.[String.length w - 1] = 'm' in
  let digits = if minutes then String.sub w 0 (String.length w - 1) else w in
  match float_of_string_opt digits with
  | Some x when x >= 0. -> Ok (if minutes then x *. 60. else x)
  | Some _ | None -> Error (Printf.sprintf "line %d: %S is no time: seconds, or minutes with m" n w)

let number n w = match int_of_string_opt w with Some x when x >= 0 -> Ok x | Some _ | None -> Error (Printf.sprintf "line %d: %S is no count" n w)

let text texts n name =
  match Texts.find_opt name texts with Some t -> Ok t | None -> Error (Printf.sprintf "line %d: no text %s above this line" n name)

let commas w = List.filter (( <> ) "") (String.split_on_char ',' w)

let surface_of n = function
  | [] -> Error (Printf.sprintf "line %d: a cut names its surface: one module, or modules after commas" n)
  | ms -> Ok ms

let killed n = function
  | "put" -> Ok During_put
  | "commit" -> Ok During_commit
  | w -> Error (Printf.sprintf "line %d: a kill stops a put or a commit, not %s" n w)

(* Verbs of one word, and verbs that take one card or path. *)
let bare = [ ("land", Land); ("follow", Follow); ("sync", Sync); ("stop", Stop); ("offline", Offline); ("online", Online); ("rebase-trunk", Rebase_trunk) ]

let one_word =
  [ ("claim", fun c -> Claim c); ("put", fun c -> Put c); ("commit", fun c -> Commit c); ("done", fun c -> Done c);
    ("flash", fun c -> Flash c); ("hand-back", fun c -> Hand_back c); ("need", fun p -> Need p) ]

let verb texts n = function
  | [ w ] when List.mem_assoc w bare -> Ok (List.assoc w bare)
  | [ w; x ] when List.mem_assoc w one_word -> Ok ((List.assoc w one_word) x)
  | [ "cut"; card; surface ] -> Result.map (fun surface -> Cut { card; surface }) (surface_of n (commas surface))
  | [ "extend"; card; module_ ] -> Ok (Extend { card; module_ })
  | [ "write"; card; path; name ] -> Result.map (fun text -> Write { card; path; text }) (text texts n name)
  | [ "insert"; card; path; anchor; name ] ->
      let* after = text texts n anchor in
      Result.map (fun text -> Insert { card; path; after = String.trim after; text }) (text texts n name)
  | [ "step"; card; m ] -> Result.map (fun minutes -> Step { card; minutes }) (number n m)
  | [ "kill"; during; card; ms ] ->
      let* during = killed n during in
      Result.map (fun after_ms -> Kill { during; card; after_ms }) (number n ms)
  | ws -> Error (Printf.sprintf "line %d: no step %S" n (String.concat " " ws))

let expectation texts n = function
  | [ "landed"; agent; k ] -> Result.map (fun commits -> Landed { agent; commits }) (number n k)
  | [ "trunk-holds"; path; name ] -> Result.map (fun text -> Trunk_holds { path; text }) (text texts n name)
  | [ "trunk-green" ] -> Ok Trunk_green
  | [ "never-refused"; agent ] -> Ok (Never_refused agent)
  | [ "refused-at-most"; agent; k ] -> Result.map (fun times -> Refused_at_most { agent; times }) (number n k)
  | [ "blocked-at-most"; agent; w ] -> Result.map (fun seconds -> Blocked_at_most { agent; seconds }) (time n w)
  | [ "redone-at-most"; agent; k ] -> Result.map (fun commits -> Redone_at_most { agent; commits }) (number n k)
  | ws -> Error (Printf.sprintf "line %d: no expectation %S" n (String.concat " " ws))

let empty = { id = ""; title = ""; tier = Nightly; clock = Virtual; modules = []; arrows = []; derived = []; settings = []; cards = []; files = []; steps = []; expects = [] }

(* One line of the header that draws the scratch project, added to what was read so far. Lists are kept newest first. *)
let world texts s n = function
  | [ "modules"; ms ] -> Ok { s with modules = commas ms }
  | [ "arrow"; a; b ] -> Ok { s with arrows = (a, b) :: s.arrows }
  | "derived" :: path :: (_ :: _ as command) -> Ok { s with derived = { path; command = String.concat " " command } :: s.derived }
  | "setting" :: key :: value -> Ok { s with settings = (key, String.concat " " value) :: s.settings }
  | [ "card"; id; surface ] -> Ok { s with cards = { id; surface = commas surface } :: s.cards }
  | [ "file"; path; name ] -> Result.map (fun t -> { s with files = (path, t) :: s.files }) (text texts n name)
  | ws -> Error (Printf.sprintf "line %d: no line starts %S" n (String.concat " " ws))

(* One line of the header: the scenario's own name, tier and clock, or a line of its world. *)
let header texts s n = function
  | "scenario" :: id :: title -> Ok { s with id; title = String.concat " " title }
  | [ "tier"; "push" ] -> Ok { s with tier = Push }
  | [ "tier"; "trunk" ] -> Ok { s with tier = Trunk }
  | [ "clock"; "real" ] -> Ok { s with clock = Real }
  | ws -> world texts s n ws

(* One line of the header or the script. *)
let line texts s n = function
  | "at" :: w :: agent :: rest ->
      let* at = time n w in
      Result.map (fun verb -> { s with steps = { at; agent; verb; line = n } :: s.steps }) (verb texts n rest)
  | "expect" :: rest -> Result.map (fun e -> { s with expects = e :: s.expects }) (expectation texts n rest)
  | ws -> header texts s n ws

let item (s, texts) = function
  | Block (_, name, t) -> Ok (s, Texts.add name t texts)
  | Words (n, ws) -> Result.map (fun s -> (s, texts)) (line texts s n ws)

let finished s =
  let s = { s with arrows = List.rev s.arrows; derived = List.rev s.derived; settings = List.rev s.settings; cards = List.rev s.cards; files = List.rev s.files;
                   steps = List.rev s.steps; expects = List.rev s.expects } in
  if s.id = "" then Error "no line scenario <id> <title>"
  else if s.modules = [] then Error (s.id ^ ": no line modules <a,b>")
  else if s.steps = [] then Error (s.id ^ ": no step")
  else Ok s

let parse source =
  let* items = blocks 1 [] (String.split_on_char '\n' source) in
  let* s, _ = List.fold_left (fun acc i -> Result.bind acc (fun a -> item a i)) (Ok (empty, Texts.empty)) items in
  finished s

let agents s = List.fold_left (fun acc st -> if List.mem st.agent acc then acc else acc @ [ st.agent ]) [] s.steps

let claimed = function
  | Claim c -> Some c
  | Cut _ | Extend _ | Write _ | Insert _ | Put _ | Commit _ | Done _ | Land | Follow | Sync | Step _ | Flash _ | Hand_back _ | Need _ | Stop | Kill _ | Offline
  | Online | Rebase_trunk -> None

let expectation_text = function
  | Landed { agent; commits } -> Printf.sprintf "landed %s %d" agent commits
  | Trunk_holds { path; _ } -> "trunk-holds " ^ path
  | Trunk_green -> "trunk-green"
  | Never_refused a -> "never-refused " ^ a
  | Refused_at_most { agent; times } -> Printf.sprintf "refused-at-most %s %d" agent times
  | Blocked_at_most { agent; seconds } -> Printf.sprintf "blocked-at-most %s %.0f" agent seconds
  | Redone_at_most { agent; commits } -> Printf.sprintf "redone-at-most %s %d" agent commits
