type outcome =
  | Ok_
  | Refused of { holder : string option; retry_in : float option }
  | Trunk_moved
  | Failed of string
  | Killed

let find sub text =
  let n = String.length sub and m = String.length text in
  let rec go i = if i + n > m then None else if String.sub text i n = sub then Some (i + n) else go (i + 1) in
  go 0

let word_after sub text =
  match find sub text with
  | None -> None
  | Some i ->
      let rest = String.sub text i (String.length text - i) in
      let w = List.hd (String.split_on_char ' ' (String.trim rest)) in
      let w = String.concat "" (String.split_on_char '.' (String.concat "" (String.split_on_char ',' w))) in
      if w = "" then None else Some w

let holder_of text = match word_after "held by " text with Some w -> Some w | None -> word_after "occupied by " text
let minutes_left text = Option.bind (word_after "runs out in " text) float_of_string_opt

let first_line text =
  let lines = List.filter (fun l -> String.trim l <> "") (String.split_on_char '\n' text) in
  match List.find_opt (fun l -> String.starts_with ~prefix:"p8" l) lines with Some l -> l | None -> ( match lines with l :: _ -> l | [] -> "")

let moved text = List.exists (fun w -> find w text <> None) [ "[rejected]"; "fetch first"; "non-fast-forward"; "stale info"; "failed to push some refs"; "cannot lock ref" ]

(* What a verb asks of the board, for judging how its command ended. *)
type role = Asks | Lands | Plain

let role (v : Scenario.verb) =
  match v with
  | Claim _ | Extend _ | Write _ | Insert _ | Put _ -> Asks
  | Land -> Lands
  | Cut _ | Commit _ | Done _ | Follow | Sync | Step _ | Flash _ | Hand_back _ | Need _ | Stop | Kill _ | Offline | Online
  | Rebase_trunk -> Plain

let judge (verb : Scenario.verb) (e : Scenario_spawn.ended) =
  match e.code with
  | Killed -> Killed
  | Exited 0 -> Ok_
  | Exited 3 when role verb = Asks ->
      Refused { holder = holder_of e.output; retry_in = Option.map (fun m -> m *. 60.) (minutes_left e.output) }
  | Exited _ when role verb = Lands && moved e.output -> Trunk_moved
  | Exited _ -> Failed (first_line e.output)
