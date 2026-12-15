open Resolving

(* The modules a card works on: the ones the schematic gives it, then the ones it was extended into. *)
let surface_of drawn (cur : Card_types.card) = drawn @ List.filter (fun m -> not (List.mem m drawn)) (Option.value cur.extended ~default:[])

(* A card as the schematic draws it now, or None when the board says the same. The schematic is the source. *)
let reboxed c (cur : Card_types.card) =
  let given k = Jx.field c k <> `Null in
  let no_commit = Jx.str_opt c "no_commit" and contract = if given "contract" then Some (Jx.strings c "contract") else None in
  let drawn = Jx.strings c "surface" in
  let stale = cur.module_ <> Jx.str c "module" || cur.no_commit <> no_commit || cur.contract <> contract in
  if (not stale) && ((not (given "surface")) || (cur.surface = surface_of drawn cur && cur.box = None)) then None
  else
    Some { cur with module_ = Jx.str c "module"; box = None; surface = (if given "surface" then surface_of drawn cur else cur.surface);
                    no_commit = (if no_commit = Some "" then None else no_commit); contract = (if contract = Some [] then None else contract) }

let write (p : Project.t) ~blob card body say =
  match Board.write_card ~follow:[ State.follower p ] p.repo ~project:p.schematic.name ~blob card { Board.author = "p8"; body; say } with
  | Ok _ -> () | Error e -> raise (Stop ("p8: the board was not written: " ^ e))

(* One card of the schematic on the board: opened when the board has none, reboxed when it draws it otherwise. *)
let in_step (p : Project.t) c =
  let id = Jx.str c "id" in
  match Board.read_card p.repo ~project:p.schematic.name id with
  | Error e -> raise (Stop ("p8: " ^ e))
  | Ok None -> (
      let fields = match c with `Assoc l -> List.filter (fun (k, _) -> k <> "status" && k <> "owner") l | _ -> [] in
      match Card_types.card_of_json (`Assoc (fields @ [ ("status", `String "open"); ("owner", `Null) ])) with
      | Error e -> raise (Stop (sprintf "p8: the card %s cannot go on the board: %s. A card is the type Card of core/types/card.types." id e))
      | Ok card -> write p ~blob:None card (Event_types.Open { card = id; agent = None; why = None }) (sprintf "card %s opened" id))
  | Ok (Some (blob, cur)) ->
      Option.iter (fun card -> write p ~blob:(Some blob) card (Event_types.Rebox { card = id }) (sprintf "card %s takes its box from its surface in the schematic" id)) (reboxed c cur)

(* The push hook that refuses a push to main while pull requests are required, where Git looks for it. *)
let guard (p : Project.t) ~entry =
  match Board_store.where p.repo with
  | Error e -> raise (Stop ("p8: " ^ e))
  | Ok w ->
      Proc.mkdir_p (Filename.dirname w.hook);
      Proc.write_file w.hook (Board_reach.guard_hook ~entry);
      Unix.chmod w.hook 0o755

let board (p : Project.t) ~entry =
  let cards = Jx.list p.schematic.raw "cards" in
  List.iter (in_step p) cards;
  (match Board.sync ~tool:entry p.repo with Ok _ -> () | Error why -> Finishing.stranded p why);
  Printf.printf "board ready: %d cards\n" (List.length cards);
  guard p ~entry;
  print_endline "guard installed: a push to main is refused while delivery.pull_requests is true"
