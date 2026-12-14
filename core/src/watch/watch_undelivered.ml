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

(* What delivers the commits of one card, by where they are: on this clone's trunk, in no object of this clone, or in
   this clone beside its trunk. *)
let way_out (p : Project.t) ~here l =
  let gone = List.filter (fun (sha, _) -> match Git.resolve p.repo sha with Ok (Some _) -> false | Ok None | Error _ -> true) l.commits in
  if here then "This clone's trunk holds it: deliver it with p8 pr."
  else if gone <> [] then
    Printf.sprintf
      "This clone does not hold %s, so it is only in the clone of %s, which must not be reset: deliver it from there with p8 pr. If it was delivered since, p8 follow brings it here."
      (String.concat ", " (List.map fst gone)) (String.concat " and that of " (List.sort_uniq compare (List.map snd gone)))
  else
    Printf.sprintf
      "This clone holds it, but not on its trunk, so a branch may be waiting to land: git branch -a --contains %s. Land that branch, or bring the commit to the trunk and deliver it with p8 pr."
      (fst (List.nth l.commits (List.length l.commits - 1)))

let faults (p : Project.t) ~now ~limit lates =
  let late = List.sort (fun a b -> compare a.card b.card) (List.filter (past ~now ~limit) lates) in
  let lost = match if late = [] then None else Watch_stopped.carried p with
    | None -> []
    | Some landed -> List.filter (fun l -> not (List.mem l.card landed)) late in
  let here = if lost = [] then [] else Option.value (Watch_stopped.carried ~commits:(Watch_stopped.trunk ^ "..HEAD") p) ~default:[] in
  let at = match if lost = [] then Ok None else Git.resolve p.repo Watch_stopped.trunk with Ok (Some sha) -> String.sub sha 0 8 | Ok None | Error _ -> "?" in
  let fault l =
    Printf.sprintf
      "fault line: the card %s is done, and no commit on origin's trunk, last seen here at %s, carries it: %s. It has waited %.0f minutes for delivery, past the %d that are %d times flow.card_minutes. %s"
      l.card at (String.concat ", " (List.map (fun (sha, agent) -> sha ^ " by " ^ agent) l.commits)) (minutes ~now l) (patience * limit) patience
      (way_out p ~here:(List.mem l.card here) l)
  in
  List.map fault lost
