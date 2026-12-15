open Resolving

let acceptance = "6-acceptance"  (* the founding card at which a person accepts the project by name *)
let cards_drawn (p : Project.t) = Jx.list p.schematic.raw "cards"
let ids p = List.map (fun c -> Jx.str c "id") (cards_drawn p)

let rec upto x = function [] -> [] | y :: rest -> if y = x then [ y ] else y :: upto x rest

(* The founding cards: every card up to the acceptance, then the one that cuts the first building cards. *)
let founding p = if List.mem acceptance (ids p) then upto acceptance (ids p) @ [ "7-first-cards" ] else []

(* Only the founding cards up to the acceptance are claimed before a person accepts the project. *)
let refuse_unfounded (p : Project.t) card =
  let all = ids p in
  if List.mem acceptance all && not (List.mem card (upto acceptance all)) && not (String.starts_with ~prefix:"Signed off" (Jx.str p.schematic.raw "status")) then
    raise (Stop (sprintf "p8: the founding of %s is not accepted yet, so %s cannot be claimed. The person accepts it at the card %s: p8 init . --accept shows what they accept." p.schematic.name card acceptance))

(* What a card may touch, for a person: the homes and files of the modules in its surface. *)
let box (p : Project.t) (c : Card_types.card) =
  let mods = Jx.list p.schematic.raw "modules" in
  let of_ key m = match List.find_opt (fun x -> Jx.str x "id" = m) mods with Some x -> Jx.strings x key | None -> [] in
  List.concat_map (fun m -> List.map (fun h -> h ^ "/") (of_ "homes" m)) c.surface @ List.concat_map (of_ "files") c.surface

let step_of (b : Card_types.handback) =
  match (b.step, b.of_) with Some s, Some o -> sprintf "step %d of %d: %s" s o (Option.value b.note ~default:"no note") | _ -> "no flashed step"

let handed_back_line (c : Card_types.card) =
  Option.fold ~none:[] ~some:(fun (b : Card_types.handback) ->
      let silent = Option.fold ~none:"" ~some:(fun m -> sprintf ", silent for %d minutes" (truncate m)) b.silent_minutes in
      [ sprintf "Handed back by %s: %s. %s held it and left it at %s%s." b.by b.why b.held_by (step_of b) silent ]) c.handed_back

(* What a card tells the agent that claims it: what to do, in order, its rule and what closes it. *)
let card_lines (p : Project.t) (c : Card_types.card) =
  let drawn = List.find_opt (fun x -> Jx.str x "id" = c.id) (cards_drawn p) in
  let pick key own = match drawn with Some x -> Jx.str_opt x key | None -> own in
  let steps = match drawn with Some x -> Jx.strings x "do" | None -> Option.value c.do_ ~default:[] in
  (if steps = [] then [] else "Do:" :: List.mapi (fun n s -> sprintf "  %d. %s" (n + 1) s) steps)
  @ Option.fold ~none:[] ~some:(fun r -> [ "Rule: " ^ r ]) (pick "rule" c.rule)
  @ Option.fold ~none:[] ~some:(fun r -> [ "Accept: " ^ r ]) (pick "accept" c.accept)

let read (p : Project.t) card = match Board.read_card p.repo ~project:p.schematic.name card with Ok found -> Option.map snd found | Error e -> raise (Stop ("p8: " ^ e))

let refuse_done (c : Card_types.card) agent =
  if c.status = Card_types.Done then
    raise (Stop (sprintf "p8: the card %s is done, closed by %s, and a done card stays done. Cut a follow-up and claim that: p8 cut <new-card> --module %s --title \"...\" --surface %s --agent %s"
                   c.id (Option.value c.owner ~default:"None") c.module_ (String.concat "," c.surface) agent))

(* A command's own options and flags, and the rest read as {!Committing.ask_of} reads a card's ask. *)
let split ~opts ~flags words =
  let rec go own fl rest = function
    | [] -> (List.rev own, fl, List.rev rest)
    | f :: tl when List.mem f flags -> go own (f :: fl) rest tl
    | k :: v :: tl when List.mem k opts -> go ((k, v) :: own) fl rest tl
    | w :: tl -> go own fl (w :: rest) tl in
  let own, fl, rest = go [] [] [] words in
  Result.map (fun a -> (own, fl, a)) (Committing.ask_of rest)

let no_module (p : Project.t) agent m =
  if not (List.exists (fun (x : Schematic.module_) -> x.id = m) p.schematic.modules) then
    raise (Stop (sprintf "p8: no module %s in the schematic. p8 claim --module takes a module, never a path. A file that belongs to no module is a hole in the schematic: record it with p8 need .p8/schematic.json --agent %s --why \"...\"" m agent))

(* A claim, or with --module an extension, decided by {!Asking}, with the card's own checks before and its box after. *)
let claimed (a : Taking.ask) own =
  let m = List.assoc_opt "--module" own and why = Option.value (List.assoc_opt "--why" own) ~default:"" in
  (match m with
   | Some _ when String.trim why = "" -> raise (Stop "p8: say why the card needs the module: --why \"...\"")
   | Some m -> ignore (Committing.held a); no_module a.p a.agent m
   | None -> refuse_unfounded a.p a.card; Option.iter (fun c -> refuse_done c a.agent) (read a.p a.card));
  let asked = (match m with Some m -> [ "extend"; a.card; m; "--why"; why ] | None -> [ "claim"; a.card ]) @ [ "--agent"; a.agent; "--project"; a.p.root; "--tool"; a.entry ] in
  let rc = match Asking.parse asked with Ok (_, ask) -> Asking.run a.p { ask with worked = a.worked } | Error e -> prerr_endline ("p8b: " ^ e); 2 in
  if rc = 0 then Option.iter (fun c ->
      print_endline "Your box:";
      List.iter print_endline (List.map (fun l -> "  " ^ l) (box a.p c) @ if m = None then handed_back_line c @ card_lines a.p c else [])) (read a.p a.card);
  rc

let main words =
  match split ~opts:[ "--module"; "--why" ] ~flags:[] words with
  | Error e -> prerr_endline ("p8b: " ^ e); 2
  | Ok (own, _, a) -> (try claimed a own with Stop said -> flush stdout; prerr_endline said; 1 | Taking.Refused rc -> flush stdout; rc)
