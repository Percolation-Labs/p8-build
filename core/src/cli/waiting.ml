open Resolving

type wait = Copy of string | Contract of string list  (** a file another card has open, or a card in hand and the contracts it holds *)

type look = { held : string list; lapses : float option; waits : (string * wait) list; each_other : string list }

let until ~now m = let at = Unix.gmtime (now +. (m *. 60.)) in sprintf " until %02d:%02d UTC" at.tm_hour at.tm_min
let kind_is k (e : Git.event) = Jx.str_opt e.json "kind" = Some k

(* The agents refused this file within the window and not granted it since, in the order they were first refused. [WAIT-2] *)
let queue (events : Git.event list) path ~since =
  let first = List.fold_left (fun acc (e : Git.event) -> match (e.agent, Jx.str_opt e.json "path") with
      | Some ag, Some p when kind_is "occupied" e && p = path && e.t >= since && not (List.mem_assoc ag acc) -> acc @ [ (ag, e.t) ]
      | _ -> acc) [] events in
  let granted ag = List.fold_left (fun best (e : Git.event) -> if e.agent = Some ag && kind_is "lease" e && List.mem path (Jx.strings e.json "files") then e.t else best) (-1.) events in
  List.map fst (List.stable_sort (fun (_, x) (_, y) -> compare x y) (List.filter (fun (ag, t) -> granted ag < t) first))

(* What one card waits for, in words, with the card it waits on and when that one's lease runs out; none once it is free. *)
let held_by (a : Taking.ask) ~seen ~now ~term ~holds ~events (cards : Card_types.card list) thing =
  match List.find_opt (fun (c : Card_types.card) -> c.id = thing) cards with
  | Some ({ Card_types.status = Doing; owner = Some h; _ } as c) ->
      let ms = Option.value c.contract ~default:[] in
      let holding = if ms = [] then "" else ", who holds the contract of " ^ String.concat ", " ms in
      Some (sprintf "card %s is in the hands of %s%s: this waits for it to be done, parked or handed back" c.id h holding, Some (c.id, Contract ms), None)
  | Some _ -> None
  | None -> (
      match Who.answer seen ~now ~term_minutes:term ~holds (Lease.File thing) with
      | Who.Held { hold; left } when hold.card <> a.card ->
          let left_words = Option.fold ~none:"" ~some:(until ~now) left in
          Some (sprintf "%s is held by %s on card %s%s: an open copy, so this waits for it to be closed" thing hold.holder hold.card left_words,
                Some (hold.card, Copy thing), Option.map (fun m -> now +. (60. *. m)) left)
      | _ -> (
          match queue events thing ~since:(now -. (60. *. float_of_int term)) with
          | first :: _ as line when first <> a.agent && List.mem a.agent line -> Some (sprintf "%s is free, and %s was refused it first" thing first, None, None)
          | _ -> None))

let words = function Copy p -> "the open copy of " ^ p | Contract ms -> "the card, which holds the contract of " ^ String.concat ", " ms

let refused ~by ~on (e : Git.event) = kind_is "occupied" e && Jx.str_opt e.json "wanted" = Some by && e.card = Some on

(* Whether this card still holds what the refusal was for. *)
let still (a : Taking.ask) holds (e : Git.event) =
  let thing = match (Jx.str_opt e.json "path", Jx.str_opt e.json "module") with Some p, _ -> Some (Lease.File p) | None, m -> Option.map (fun m -> Lease.Contract m) m in
  Option.fold ~none:false ~some:(fun t -> List.exists (fun (h : Lease.hold) -> h.card = a.card && h.thing = t) holds) thing

(* Who gives way: the card that only has to close a copy; of two that both do, the one refused last. *)
let gives_way (a : Taking.ask) x ~mine ~theirs ~mine_at ~theirs_at =
  let i_give = match (theirs, mine) with Copy _, Contract _ -> true | Contract _, _ -> false | Copy _, Copy _ -> mine_at >= theirs_at in
  match theirs with
  | Copy p when i_give -> sprintf "%s gives way: p8 open %s %s --agent %s --close, and opens it again once %s is through" a.card a.card (Opening.quoted p) a.agent x
  | _ -> sprintf "%s gives way: its holder closes %s, and opens it again once %s is through" x (match mine with Copy p -> p | Contract _ -> "what it holds") a.card

(* The other card's newest refusal on something this card still holds: then the two wait on each other. [WAIT-5] *)
let each_other (a : Taking.ask) ~holds ~events (x, mine) =
  match List.find_opt (fun e -> refused ~by:x ~on:a.card e && still a holds e) (List.rev events) with
  | None -> None
  | Some e ->
      let theirs = match Jx.str_opt e.json "path" with Some p -> Copy p | None -> Contract [ Jx.str e.json "module" ] in
      let mine_at = List.fold_left (fun t (m : Git.event) -> if refused ~by:a.card ~on:x m then m.t else t) 0. events in
      Some (sprintf "card %s and card %s wait on each other: %s waits for %s, and %s for %s, which %s holds. Neither wakes until one gives way. %s."
              a.card x a.card (words mine) x (words theirs) a.card (gives_way a x ~mine ~theirs ~mine_at ~theirs_at:e.t))

(* One look at every thing waited for, on the board as this clone holds it. *)
let look (t : Opening.t) =
  let a = t.a in
  let read = Result.bind (Clock.now ()) (fun now -> Result.bind (Ground.read_board a.p a.worked) (fun (seen, holds) ->
      Result.bind (Board.cards a.p.repo ~project:a.p.schematic.name) (fun cards -> Result.map (fun events -> (now, seen, holds, cards, events)) (Ground.board_events a.p)))) in
  match read with
  | Error e -> raise (Stop ("p8: could not read the clock or the board, so nobody's hold is known: " ^ e))
  | Ok (now, seen, holds, cards, events) ->
      let found = List.filter_map (held_by a ~seen ~now ~term:(Watch_stopped.term a.p) ~holds ~events cards) t.paths in
      let waits = List.filter_map (fun (_, w, _) -> w) found and lapses = List.filter_map (fun (_, _, l) -> l) found in
      { held = List.map (fun (s, _, _) -> s) found; lapses = (match lapses with [] -> None | l -> Some (List.fold_left min infinity l));
        waits; each_other = List.filter_map (each_other a ~holds ~events) waits }

(* Where this clone's board and origin's stand: origin's by one git ls-remote, which fetches nothing. *)
let refs (a : Taking.ask) =
  let tip = String.trim (Result.value (run a.p.repo [ "rev-parse"; "-q"; "--verify"; Board_git.board ]) ~default:"") in
  let theirs = if Board_reach.has_origin a.p.repo then List.hd (String.split_on_char '\t' (Result.value (run a.p.repo [ "ls-remote"; "origin"; Board_git.board ]) ~default:"")) else "" in
  (tip, String.trim theirs)

let say said lines = List.fold_left (fun said l -> if List.mem l said then said else (print_endline l; flush stdout; said @ [ l ])) said lines

(* Look again whenever either board moved or a holder's lease ran out, never on a timer alone. [WAIT-4] *)
let rec watch (t : Opening.t) ~seen ~found ~said =
  let said = say said found.each_other in
  if found.held = [] then found
  else begin
    Unix.sleepf t.every;
    let moved = refs t.a and now = Result.value (Clock.now ()) ~default:(Unix.gettimeofday ()) in
    if moved = seen && Option.fold ~none:true ~some:(fun l -> now < l) found.lapses then watch t ~seen ~found ~said
    else begin
      if snd moved <> snd seen then ignore (Ground.sync t.a.p ~tool:(Some t.a.entry));
      watch t ~seen:(refs t.a) ~found:(look t) ~said
    end
  end

let waited (t : Opening.t) =
  let started = Unix.gettimeofday () and seen = refs t.a in
  let seen = if snd seen <> "" && snd seen <> fst seen then (ignore (Ground.sync t.a.p ~tool:(Some t.a.entry)); refs t.a) else seen in
  let found = if List.mem "--look" t.flags then (let f = look t in ignore (say [] f.each_other); f) else watch t ~seen ~found:(look t) ~said:[] in
  if found.held <> [] then (print_endline ("waiting: " ^ String.concat "; " found.held); 3)
  else (Printf.printf "free: %s, after %.0f s. Ask for it again now.\n" (String.concat ", " t.paths) (Unix.gettimeofday () -. started); 0)

let main words =
  match Opening.parse words with
  | Ok t when t.paths <> [] && (List.mem "--wait" t.flags || List.mem "--look" t.flags) -> (try waited t with Stop said -> flush stdout; prerr_endline said; 1)
  | Ok _ | Error _ -> Opening.main words
