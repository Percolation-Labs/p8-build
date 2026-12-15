(* The caps on the board: a cut waits while the board has too many open cards or open needs [PHIL-26]. *)
open Resolving

type step = { module_ : string; size : int; age : float; line : string }

let shown = 5 and open_cards = 20

let card_steps (p : Project.t) cards (events : Git.event list) =
  let first id = Option.value ~default:0. (List.find_map (fun (i, (e : Git.event)) -> if e.card = Some id then Some (float_of_int i) else None) (List.mapi (fun i e -> (i, e)) events)) in
  let apart = Claiming.founding p in
  List.filter_map (fun (c : Card_types.card) -> if c.status = Card_types.Open && not (List.mem c.id apart) then
      Some { module_ = c.module_; size = 1; age = first c.id; line = sprintf "p8 claim %s --agent <agent>, or p8 park %s --why \"<reason>\"" c.id c.id } else None) cards

let need_steps (p : Project.t) agent =
  let needs = match Result.bind (Board_git.tip p.repo Board_git.board) (fun at -> Result.bind (Moment.read p ~at ~changed:[] ~event:None ~worked:[]) Needs.read) with
    | Ok ns -> List.filter Needs.unclaimed ns | Error e -> raise (Stop ("p8: " ^ e)) in
  let nested = match Who.nested p with Ok n -> n | Error e -> raise (Stop ("p8: " ^ e)) in
  let paths = List.sort_uniq compare (List.filter_map (fun (n : Needs.t) -> n.path) needs) in
  let file path =
    let ns = List.filter (fun (n : Needs.t) -> n.path = Some path) needs in
    let inside = List.exists (fun n -> String.starts_with ~prefix:(n ^ "/") path) nested in
    let m = match Ownership.owners p.schematic path with m :: _ when not inside -> m | _ -> "" in
    { module_ = m; size = List.length ns; age = List.fold_left (fun a (n : Needs.t) -> Float.min a n.t) infinity ns;
      line = sprintf "p8 needs --take %s --agent %s   (%d need%s: %s)" (Opening.quoted path) agent (List.length ns) (if List.length ns = 1 then "" else "s") (String.concat ", " (List.map (fun (n : Needs.t) -> n.id) ns)) } in
  List.map file paths @ List.filter_map (fun (n : Needs.t) -> if n.path = None then Some { module_ = ""; size = 1; age = n.t; line = sprintf "p8 needs --take --need %s --agent %s" n.id agent } else None) needs

(* The steps to take first: those of the module with the most open, of two alike the one that waited longest; oldest first. *)
let batch steps =
  let mods = List.sort_uniq compare (List.map (fun s -> s.module_) steps) in
  let group m = List.filter (fun s -> s.module_ = m) steps in
  let weight g = (List.fold_left (fun n s -> n + s.size) 0 g, -.List.fold_left (fun a s -> Float.min a s.age) infinity g) in
  let most = List.fold_left (fun best m -> let g = group m in match best with Some b when weight b >= weight g -> best | _ -> Some g) None mods in
  List.stable_sort (fun x y -> compare x.age y.age) (Option.value most ~default:[])

let cards_how = "Claim a card to do it. Park one that is refused, or that another card now covers, and say which in the reason."
let closes = "'Answers: <who asked> (<need>): <what>: taken in' or ': refused, <reason>'. One that an earlier commit answered, or that went stale, needs no take and no commit: p8 needs --close <need> --agent <you> --commit <hash>, or --why \"<reason>\"."
let needs_how = "The take is the cut here, and no cap stops it: it puts the needs on the card that has the module, or opens one. With --card <card> the needs of any other file join the same card. Each need closes with a line in a commit on that card, " ^ closes
let loose_how = "No cap stops a take. With --card <card> these needs join one card and a commit on it answers them. Without it a commit of your own does. Each need closes with a line in that commit, " ^ closes

let refusal what key cap steps how loose =
  let count = List.fold_left (fun n s -> n + s.size) 0 steps in
  if count < cap || steps = [] then []
  else
    let first = batch steps in
    let m = (List.hd first).module_ in
    let where = if m = "" then "in no module" else "in the module " ^ m in
    (sprintf "p8: the board has %d open %s and %s is %d. Nothing was cut. Deal with this batch first, the %d %s, oldest first:" count what key cap (List.fold_left (fun n s -> n + s.size) 0 first) where
     :: List.filteri (fun i _ -> i < shown) (List.map (fun s -> "  " ^ s.line) first))
    @ (if List.length first > shown then [ sprintf "  and %d more like these" (List.length first - shown) ] else []) @ [ (if m = "" then loose else how) ]

let at_cap (a : Taking.ask) =
  let cards = match Board.cards a.p.repo ~project:a.p.schematic.name with Ok cs -> cs | Error e -> raise (Stop ("p8: " ^ e)) in
  let events = match Ground.board_events a.p with Ok es -> es | Error e -> raise (Stop ("p8: " ^ e)) in
  refusal "cards" "the cap" open_cards (card_steps a.p cards events) cards_how cards_how
  @ refusal "needs" "flow.max_open_needs" (Settings.number a.p.config "flow.max_open_needs") (need_steps a.p a.agent) needs_how loose_how

(* Only a refusal is worth asking origin about: what another machine answered since may have made room. *)
let refuse_at_cap (a : Taking.ask) = if at_cap a <> [] then (ignore (Ground.sync a.p ~tool:(Some a.entry)); match at_cap a with [] -> () | said -> raise (Stop (String.concat "\n" said)))

