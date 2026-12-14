type t = {
  id : string; key : string; agent : string; path : string option; why : string; t : float; taken_by : string option; card : string option;
  answered_in : string option; verdict : string option; closed_by : string option; reason : string option; over : string option;
}

type answer = { commit : string; author : string; at : float; card : string; agent : string; need : string option; text : string }

let ( let* ) = Result.bind
let sprintf = Printf.sprintf
let settled n = n.answered_in <> None || n.closed_by <> None
let waited_on n = not (settled n || n.over <> None)
let unclaimed n = waited_on n && n.taken_by = None

let state n =
  let words = Option.value ~default:"" in
  match n with
  | { closed_by = Some by; answered_in = Some sha; _ } -> sprintf "answered in %s, closed by %s" (String.sub sha 0 (min 8 (String.length sha))) by
  | { closed_by = Some by; reason; _ } -> sprintf "closed by %s: %s" by (words reason)
  | { answered_in = Some sha; taken_by; verdict; _ } -> sprintf "answered by %s in %s: %s" (words taken_by) sha (words verdict)
  | { over = Some why; _ } -> "waits for nobody: " ^ why
  | { taken_by = Some by; card; _ } -> "taken by " ^ by ^ Option.fold ~none:"" ~some:(( ^ ) " on card ") card
  | _ -> "unclaimed"

(* The agent a line names, what stands in brackets after it, and the words after the colon. *)
let parted rest =
  let cut s i = (String.trim (String.sub s 0 i), String.sub s (i + 1) (String.length s - i - 1)) in
  let colon = String.index_opt rest ':' in
  match (String.index_opt rest '(', colon) with
  | Some b, Some c when b < c -> (
      let agent, rest = cut rest b in
      match String.index_opt rest ')' with
      | None -> None
      | Some e -> (
          let named, rest = cut rest e in
          match String.index_opt rest ':' with
          | Some c when String.trim (String.sub rest 0 c) = "" -> Some (agent, Some named, snd (cut rest c))
          | _ -> None))
  | _, Some c -> let agent, text = cut rest c in Some (agent, None, text)
  | _, None -> None

let is_id s = String.length s = 8 && String.starts_with ~prefix:"n-" s && String.for_all (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false) (String.sub s 2 6)

let answers_of ~commit ~author ~at ~card message =
  let line l =
    let prefix = "Answers:" in
    let size = String.length prefix in
    if not (String.starts_with ~prefix l) then None
    else
      match parted (String.sub l size (String.length l - size)) with
      | Some (agent, named, text) when agent <> "" ->
          Some { commit; author; at; card; agent; need = Option.bind named (fun n -> if is_id n then Some n else None); text = String.trim text }
      | _ -> None
  in
  List.filter_map line (String.split_on_char '\n' message)

(* The answered needs by id: the lines that name one first, then each other line for the oldest need it reaches. *)
let answered needs given =
  let after n a = n.taken_by <> None && a.at >= Float.trunc n.t in
  let reaches n a = after n a && a.agent = n.agent && (match n.card with Some c -> a.card = c | None -> Some a.author = n.taken_by) in
  let taking fits found a =
    match List.find_opt (fun n -> (not (List.mem_assoc n.id found)) && fits n a) needs with Some n -> (n.id, a) :: found | None -> found in
  let by_name, spare = List.partition (fun a -> a.need <> None) given in
  let named = List.fold_left (taking (fun n a -> a.need = Some n.id && after n a)) [] by_name in
  List.fold_left (taking reaches) named spare

let has_words words text =
  let n = String.length words in
  let rec at i = i + n <= String.length text && (String.sub text i n = words || at (i + 1)) in
  at 0

let verdict text = if has_words "refused" text then "refused" else if has_words "taken in" text then "taken in" else "unsaid"

(* Who has which card after one more event: a claim gives it to one agent, and its end takes it from all. *)
let hands held (e : Git.event) =
  match (e.kind, e.card, e.agent) with
  | Git.Claim, Some card, Some agent -> (card, agent) :: List.remove_assoc card held
  | (Git.Done | Git.Parked | Git.Handed_back), Some card, _ -> List.remove_assoc card held
  | _ -> held

let ended (cards : Card_types.card list) id =
  List.find_map (fun (c : Card_types.card) -> if c.id <> id then None else match c.status with Done -> Some "done" | Parked -> Some "parked" | Open | Doing | Waiting -> None) cards

let over ~events ~cards ~mine n =
  let opened (e : Git.event) =
    e.kind = Git.Other "lease" && e.t > n.t && e.agent = Some n.agent && Option.fold ~none:false ~some:(fun p -> List.mem p (Jx.strings e.json "files")) n.path in
  let ends = List.map (fun c -> Option.map (fun how -> (c, how)) (ended cards c)) mine in
  if List.exists opened events then Some (n.agent ^ " opened the file since")
  else if mine = [] || List.mem None ends then None
  else Some (String.concat " and " (List.map (fun (c, how) -> sprintf "its card %s is %s" c how) (List.filter_map Fun.id ends)))

(* One need event with the take that matches it and how it was closed. An old event may lack any field. *)
let asked takes (e : Git.event) =
  let agent = match e.agent with Some a when a <> "" -> a | _ -> "?" in
  let key = Board_json.line (`Float e.t) ^ "|" ^ agent in
  let words name j = match Jx.str j name with "" -> None | s -> Some s in
  let path = words "path" e.json in
  let take = List.fold_left (fun found file -> if words "path" file = path then Jx.field (Jx.field file "taken") key else found) `Null takes in
  let shut = Jx.field take "closed" in
  let why = match words "why" e.json with Some w -> w | None -> Jx.str e.json "text" in
  { id = "n-" ^ String.sub (Board_loose.sha1 key) 0 6; key; agent; path; why; t = e.t; taken_by = words "by" take; card = words "card" take;
    answered_in = words "commit" shut; verdict = (if shut = `Null then None else Some "closed"); closed_by = words "by" shut; reason = words "why" shut; over = None }

let judged ~events ~cards ~takes given =
  let step (held, found) (e : Git.event) =
    if e.kind <> Git.Need then (hands held e, found)
    else
      let n = asked takes e in
      (held, (n, List.filter_map (fun (card, agent) -> if agent = n.agent then Some card else None) held) :: found)
  in
  let found = List.rev (snd (List.fold_left step ([], []) events)) in
  let answers = answered (List.filter (fun n -> not (settled n)) (List.map fst found)) given in
  let judge (n, mine) =
    match List.assoc_opt n.id answers with
    | Some a -> { n with answered_in = Some a.commit; verdict = Some (verdict a.text) }
    | None -> if settled n then n else { n with over = over ~events ~cards ~mine n }
  in
  List.map judge found

(* Every Answers line on the trunk of this clone, the oldest first. *)
let given repo =
  let format = "--format=%x1e%h%x1f%an%x1f%at%x1f%(trailers:key=Card,valueonly,separator=%x2C)%x1f%B" in
  let lines record =
    match String.split_on_char '\x1f' record with
    | commit :: author :: at :: card :: message ->
        answers_of ~commit ~author ~at:(Option.value (float_of_string_opt at) ~default:0.) ~card:(String.trim card) (String.concat "\x1f" message)
    | _ -> []
  in
  let* head = Git.resolve repo "HEAD" in
  match head with
  | None -> Ok []
  | Some head -> Result.map (fun out -> List.concat_map lines (String.split_on_char '\x1e' out)) (Git.read repo [ "log"; "--reverse"; "--grep=^Answers:"; format; head ])

let read (m : Moment.t) =
  let* takes = Moment.files m ~folder:"needs" in
  let judged = judged ~events:m.events ~cards:m.cards ~takes in
  if List.exists (fun n -> n.taken_by <> None && not (settled n)) (judged []) then Result.map judged (given m.project.repo) else Ok (judged [])

let to_json n =
  let s v = `String v and o = Option.fold ~none:`Null ~some:(fun v -> `String v) in
  `Assoc [ ("id", s n.id); ("key", s n.key); ("agent", s n.agent); ("path", o n.path); ("why", s n.why); ("t", `Float n.t); ("taken_by", o n.taken_by); ("card", o n.card);
      ("answered_in", o n.answered_in); ("verdict", o n.verdict); ("closed_by", o n.closed_by); ("reason", o n.reason); ("over", o n.over);
      ("state", s (state n)); ("settled", `Bool (settled n)); ("waited_on", `Bool (waited_on n)); ("unclaimed", `Bool (unclaimed n)) ]
