open Resolving

type ask = { t : Taking.ask; p : Project.t; card : string; agent : string; module_ : string; title : string; surface : string list;
             accept : string option; after : string option }

let plan = ".p8/schematic.json"
let usage = ("cut", "cut <card> --agent A --module M --title T --surface M,M [--accept A] [--after C]: draw a card in the schematic, commit that one change and open it on the board")

(* ---- the drawing ---- *)

let refuse_undrawn a =
  let drawn = List.map (fun (m : Schematic.module_) -> m.id) a.p.schematic.modules in
  let missing = List.filter (fun m -> not (List.mem m drawn)) (List.sort_uniq compare (a.module_ :: a.surface)) in
  if missing <> [] then raise (Stop (sprintf "p8: no module %s in the schematic. Nothing was cut. A card names modules that are drawn: %s." (String.concat ", " missing) (String.concat ", " drawn)));
  let ids = Claiming.ids a.p and board = match Board.cards a.p.repo ~project:a.p.schematic.name with Ok cs -> cs | Error e -> raise (Stop ("p8: " ^ e)) in
  if List.mem a.card ids || List.exists (fun (c : Card_types.card) -> c.id = a.card) board then raise (Stop (sprintf "p8: the card %s exists. Nothing was cut." a.card));
  Option.iter (fun after -> if not (List.mem after ids) && not (List.exists (fun (c : Card_types.card) -> c.id = after && c.status = Card_types.Done) board) then
                 raise (Stop (sprintf "p8: no card %s in the schematic to cut %s after. Nothing was cut." after a.card))) a.after

let drawn_fields a = [ ("id", `String a.card); ("module", `String a.module_); ("title", `String a.title); ("surface", `List (List.map (fun m -> `String m) a.surface)) ]
                           @ Option.fold ~none:[] ~some:(fun x -> [ ("accept", `String x) ]) a.accept
let drawn_card a = `Assoc (drawn_fields a)

(* The schematic with the card, after the card named or at the end, without the cards that are gone, written as it was. *)
let with_card a gone text =
  match Jx.parse text with
  | Error e -> raise (Stop ("p8: " ^ e))
  | Ok (`Assoc kv as s) ->
      let cards = Jx.list s "cards" in
      let ids = List.map (fun c -> Jx.str c "id") cards in
      if List.mem a.card ids then text
      else
        let at = match a.after with Some x when List.mem x ids -> List.length (Claiming.upto x ids) | _ -> List.length ids in
        let cards = List.filteri (fun i _ -> i < at) cards @ (drawn_card a :: List.filteri (fun i _ -> i >= at) cards) in
        let s = `Assoc (List.map (fun (k, v) -> if k = "cards" then (k, `List (List.filter (fun c -> not (List.mem c gone)) cards)) else (k, v)) kv) in
        let second = match String.split_on_char '\n' text with _ :: l :: _ -> l | _ -> " " in
        Board_json.in_order (max 1 (String.length second - String.length (String.trim second))) s ^ "\n"
  | Ok _ -> raise (Stop "p8: the schematic is no JSON object")

(* The shared file with the change, landed whole or not at all: what it was and what it is now. *)
let landed a change =
  let was = List.assoc plan (Ledger.hashes a.p.root [ plan ]) in
  let blob = String.trim (git ~stdin:(change (Proc.read_file (Filename.concat a.p.root plan))) a.p.repo [ "hash-object"; "-w"; "--stdin" ]) in
  (match Landing.land_all a.p [ { Landing.path = plan; blob = Some blob; mode = 0o644 } ] with
   | Ok () -> () | Error e -> raise (Stop (sprintf "%s\np8: the drawing could not reach the shared folder. Nothing was cut." e)));
  (was, List.assoc plan (Ledger.hashes a.p.root [ plan ]))

(* A shared file a command wrote stays known as finished once it changes again. *)
let noted a was now =
  let noted = Filename.concat a.p.git_dir "p8/written.json" in
  match was with
  | Some h when List.assoc_opt plan (Ledger.written a.p) = Some h ->
      let kv = match Jx.parse (Proc.read_file noted) with Ok (`Assoc kv) -> kv | _ -> [] in
      Proc.write_file noted (Board_json.pretty (`Assoc ((plan, Option.fold ~none:`Null ~some:(fun h -> `String h) now) :: List.remove_assoc plan kv)))
  | _ -> ()

(* What a command noted it wrote there, and each card's open copy that was not edited, get the same change. *)
let kept_in_step a change (was, now) =
  noted a was now;
  let doing = List.filter (fun (c : Card_types.card) -> c.status = Card_types.Doing) (match Board.cards a.p.repo ~project:a.p.schematic.name with Ok cs -> cs | Error _ -> []) in
  let one (c : Card_types.card) =
    let book = Ledger.read a.p c.id and copy = Filename.concat (Ledger.space a.p c.id) plan in
    match List.assoc_opt plan book with
    | Some e when e.base = was && Facts.is_file copy -> (
        match change (Proc.read_file copy) with
        | text -> Proc.write_file copy text; Ledger.keep a.p c.id ((plan, { Ledger.base = now; put = (if e.put <> None then now else None) }) :: List.remove_assoc plan book)
        | exception Stop _ -> ())
    | _ -> () in
  List.iter one doing

let board_cards a = match Board.cards a.p.repo ~project:a.p.schematic.name with Ok cs -> cs | Error e -> raise (Stop ("p8: " ^ e))

(* The cards a schematic draws that are done on the board, all but the founding cards. *)
let finished a drawn =
  let board = board_cards a and apart = Claiming.founding a.p in
  List.filter (fun c -> let id = Jx.str c "id" in not (List.mem id apart) && List.exists (fun (b : Card_types.card) -> b.id = id && b.status = Card_types.Done) board) (Jx.list drawn "cards")

(* Draw the card from the schematic of the last commit, take out the done cards, commit that one change and land the
   same change in the shared folder, while the trunk is held still. A card the last commit draws is not cut again [CUT-10]. *)
let draw a =
  Landing.holding ~say:("cut", a.agent) a.p "commit.lock" (fun () ->
      let head = line a.p.repo [ "rev-parse"; "HEAD" ] and at = a.t.prefix ^ plan in
      let text = match run a.p.repo [ "cat-file"; "-p"; head ^ ":" ^ at ] with
        | Ok text -> text | Error _ -> raise (Stop (sprintf "p8: the last commit has no %s, so there is nothing to draw a card in. Commit the design first." plan)) in
      let drawn = match Jx.parse text with Ok j -> j | Error e -> raise (Stop ("p8: " ^ e)) in
      if List.mem a.card (List.map (fun c -> Jx.str c "id") (Jx.list drawn "cards")) then
        raise (Stop (sprintf "p8: the card %s is drawn in the last commit already, and the shared folder's %s is behind it. Nothing was cut." a.card plan));
      let gone = finished a drawn in
      let was = line a.p.repo [ "rev-parse"; head ^ ":" ^ at ] in
      let blob = String.trim (git ~stdin:(with_card a gone text) a.p.repo [ "hash-object"; "-w"; "--stdin" ]) in
      let tree = match Board_obj.tree a.p.repo ~base:(Some (line a.p.repo [ "rev-parse"; head ^ "^{tree}" ])) [ { Board_tree.path = at; change = Board_tree.Put blob } ] with
        | Ok t -> t | Error e -> raise (Stop ("p8: nothing was cut. " ^ e)) in
      let done_ = if gone = [] then "" else sprintf "Done, and out of the drawing: %s.\n\n" (String.concat ", " (List.map (fun c -> Jx.str c "id") gone)) in
      let commit = line ~env:(List.concat_map (fun r -> [ sprintf "GIT_%s_NAME=%s" r a.agent; sprintf "GIT_%s_EMAIL=%s@p8.local" r a.agent ]) [ "AUTHOR"; "COMMITTER" ]) a.p.repo [ "commit-tree"; tree; "-p"; head; "-m"; sprintf "card: %s\n\n%sCut: %s\nAgent: %s" a.title done_ a.card a.agent ] in
      Landing.holding a.p "landing.lock" (fun () ->
          let change = with_card a gone in
          let hashes = landed a change in  (* the folder first: a drawing that cannot land moves no trunk [CUT-11] *)
          ignore (git a.p.repo [ "update-ref"; "-m"; "p8 cut"; "HEAD"; commit; head ]);
          (match lines (git a.p.repo [ "ls-files"; "-s"; "--"; at ]) with
           | l :: _ when List.nth_opt (String.split_on_char ' ' l) 1 = Some was -> ignore (git a.p.repo [ "update-index"; "--cacheinfo"; "100644," ^ blob ^ "," ^ at ])
           | _ -> ());
          kept_in_step a change hashes);
      String.sub commit 0 7)

(* Cut a card: refused for a module not drawn, a card that exists, or a board at a cap; else drawn, committed and opened. *)
let cut a =
  refuse_undrawn a;
  Capping.refuse_at_cap a.t;
  let commit = draw a in
  let card = match Card_types.card_of_json (`Assoc (("owner", `Null) :: ("status", `String "open") :: drawn_fields a)) with Ok c -> c | Error e -> raise (Stop ("p8: " ^ e)) in
  (match Board.write_card ~follow:[ State.follower ~worked:a.t.worked a.p ] a.p.repo ~project:a.p.schematic.name ~blob:None card
           { Board.author = a.agent; body = Event_types.Open { card = a.card; agent = Some a.agent; why = None }; say = sprintf "card %s opened" a.card } with
   | Ok true -> ()
   | Ok false -> raise (Stop (sprintf "p8: the card %s is drawn in commit %s, but the board took a card of that name meanwhile. Run p8 init." a.card commit))
   | Error e -> raise (Stop ("p8: " ^ e)));
  ignore (Ground.sync a.p ~tool:(Some a.t.entry));
  Printf.printf "cut %s in commit %s: it is drawn in %s and open on the board. Put an agent on it: p8 claim %s --agent <agent>\n" a.card commit plan a.card

let read words =
  let need k own = Option.to_result ~none:(sprintf "say %s: p8b cut <card> --agent A --module M --title T --surface M,M" k) (List.assoc_opt k own) in
  let ( let* ) = Result.bind in
  let* own, _, t = Claiming.split ~opts:[ "--module"; "--title"; "--surface"; "--accept"; "--after" ] ~flags:[] words in
  let* module_ = need "--module" own in
  let* title = need "--title" own in
  let* surface = need "--surface" own in
  Ok { t; p = t.p; card = t.card; agent = t.agent; module_; title; surface = List.filter (( <> ) "") (String.split_on_char ',' surface);
       accept = List.assoc_opt "--accept" own; after = List.assoc_opt "--after" own }

let ran f words = match read words with
  | Error e -> prerr_endline ("p8b: " ^ e); 2
  | Ok a -> (try f a; 0 with Stop said -> flush stdout; prerr_endline said; 1)

let main = ran cut

(* The drawing alone, for a card the board opened by itself, as p8 needs --take opens one. *)
let draw_main = ran (fun a -> ignore (draw a))
