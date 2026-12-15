open Resolving

(* What a command of the tool last put at each path, merged with what it put now, as the tool writes written.json. *)
let note (p : Project.t) found =
  let f = Filename.concat p.git_dir "p8/written.json" in
  let was = match Jx.parse (try Proc.read_file f with Sys_error _ -> "") with Ok (`Assoc kv) -> kv | _ -> [] in
  let now = List.map (fun (k, h) -> (k, match h with Some h -> `String h | None -> `Null)) found in
  Proc.write_file (f ^ ".new") (Board_json.pretty (`Assoc (List.filter (fun (k, _) -> not (List.mem_assoc k now)) was @ now)));
  Unix.rename (f ^ ".new") f

(* Stop before writing over an edit a card's holder has not put: the copy in the scratch space is all there is of it. *)
let refuse_unfinished p (card, book) paths =
  let both = List.filter (fun f -> List.mem_assoc f book) paths in
  let mine = Ledger.hashes (Ledger.space p card) both in
  List.iter (fun f -> if List.assoc_opt f mine <> Some (List.assoc f book).Ledger.base then
      raise (Stop (sprintf "p8: nothing was written. The card %s has %s open with an edit that was never put, and this command writes the same file. Put it or close it first, with p8 put or p8 open --close." card f))) both

(* Put files a command wrote into the shared folder, all in one step and each whole, known from then on as finished;
   a card that has one open gets the same bytes in its scratch space, so its own put is not refused for it. *)
let put (p : Project.t) files =
  let paths = List.map fst files in
  Landing.holding p "landing.lock" (fun () ->
      let doing = match Board.cards p.repo ~project:p.schematic.name with Ok cs -> List.filter (fun (c : Card_types.card) -> c.status = Card_types.Doing) cs | Error e -> raise (Stop ("p8: " ^ e)) in
      let books = List.filter (fun (_, book) -> List.exists (fun f -> List.mem_assoc f book) paths) (List.map (fun (c : Card_types.card) -> (c.id, Ledger.read p c.id)) doing) in
      List.iter (fun b -> refuse_unfinished p b paths) books;
      let blob text = String.trim (git ~stdin:text p.repo [ "hash-object"; "-w"; "--stdin" ]) in
      (match Landing.land_all p (List.map (fun (f, text) -> { Landing.path = f; blob = Some (blob text); mode = 0o644 }) files) with Ok () -> () | Error e -> raise (Stop e));
      let now = Ledger.hashes p.root paths in
      note p now;
      List.iter (fun (card, book) ->
          let mine = List.filter (fun (f, _) -> List.mem_assoc f book) files in
          List.iter (fun (f, text) -> Proc.write_file (Filename.concat (Ledger.space p card) f) text) mine;
          Ledger.keep p card (List.map (fun (f, e) -> if List.mem_assoc f mine then let h = Option.join (List.assoc_opt f now) in (f, { Ledger.base = h; put = h }) else (f, e)) book)) books)
