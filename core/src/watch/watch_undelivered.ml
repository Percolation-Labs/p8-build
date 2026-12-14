type late = { card : string; closed : float; commits : (string * string) list }

(* How many times flow.card_minutes a done card may wait, as in the tool: finished cards are delivered in batches. *)
let patience = 6

let waiting (events : Git.event list) (cards : Card_types.card list) =
  let closed card =
    List.fold_left (fun last (e : Git.event) -> if e.kind = Git.Done && e.card = Some card then Some e.t else last) None events in
  let late (c : Card_types.card) =
    if c.status <> Done || Option.value c.no_commit ~default:"" <> "" then None
    else
      match Watch_stopped.committed events c.id with
      | [] -> None
      | mine ->
          let commits = List.map (fun (e : Git.event) -> (Jx.str e.json "commit", Option.value e.agent ~default:"?")) mine in
          let last = List.fold_left (fun _ (e : Git.event) -> e.t) 0. mine in
          Some { card = c.id; closed = Option.value (closed c.id) ~default:last; commits }
  in
  List.filter_map late cards

let minutes ~now l = Float.trunc ((now -. l.closed) /. 60.)
let past ~now ~limit l = minutes ~now l >= float_of_int (patience * limit)

(* The lead is half of flow.card_minutes, as for the cards that wait for an agent. *)
let told ~now ~limit lates =
  let soon l = (now -. l.closed) /. 60. >= float_of_int (patience * limit) -. (float_of_int limit /. 2.) in
  if List.exists (past ~now ~limit) lates then List.partition soon lates else ([], lates)

let line ~now ~limit l =
  Printf.sprintf
    "undelivered: the card %s is done, and no commit on origin's trunk carries it: %s. It has waited %.0f minutes for delivery, %s the %d that are %d times flow.card_minutes. p8 status says what delivers it."
    l.card (String.concat ", " (List.map (fun (sha, agent) -> sha ^ " by " ^ agent) l.commits)) (minutes ~now l)
    (if past ~now ~limit l then "past" else "soon past") (patience * limit) patience
