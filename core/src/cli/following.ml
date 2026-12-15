open Resolving

type ask = { p : Project.t; agent : string option; tool : string; prefix : string; now : float }

let waiting top ~mine ~theirs =
  List.filter_map (fun l -> if String.starts_with ~prefix:"+ " l then Some (String.sub l 2 (String.length l - 2)) else None) (lines (git top [ "cherry"; theirs; mine ]))

let changed_by top c = lines (git top [ "diff-tree"; "-r"; "--root"; "--name-only"; "--no-commit-id"; c ])
let blob_at top c path = match run top [ "rev-parse"; "-q"; "--verify"; c ^ ":" ^ path ] with Ok b -> Some (String.trim b) | Error _ -> None
let is_ancestor top a b = Result.is_ok (run top [ "merge-base"; "--is-ancestor"; a; b ])
let tree_of top c = line top [ "rev-parse"; c ^ "^{tree}" ]

let new_tree top tree files =
  let edit (path, blob) = { Board_tree.path; change = (match blob with Some b -> Board_tree.Put b | None -> Board_tree.Remove) } in
  match Board_obj.tree top ~base:(Some tree) (List.map edit files) with Ok t -> t | Error e -> raise (Stop ("p8: nothing was moved. " ^ e))

(* The derived files among these paths, from the top, each with the command that rebuilds it, as the schematic says. *)
let derived a paths =
  let declared = match Jx.parse (Proc.read_file (Filename.concat a.p.root ".p8/schematic.json")) with Ok s -> Jx.list s "modules" | Error _ -> [] in
  let command path = List.find_map (fun m -> match Jx.field (Jx.field m "derived") path with `String c when c <> "" -> Some c | _ -> None) declared in
  List.filter_map (fun p -> if String.starts_with ~prefix:a.prefix p then Option.map (fun c -> (p, c)) (command (String.sub p (String.length a.prefix) (String.length p - String.length a.prefix))) else None) paths

(* The tree with each derived file rebuilt by its command, run at the project's root in a copy of the tree. *)
let rebuilt a tree rebuild =
  let top = a.p.repo in
  let copy = Filename.concat a.p.git_dir "p8/derived" in
  ignore (Proc.run "rm" [ "-rf"; copy ]); Proc.mkdir_p copy;
  ignore (Proc.run ~stdin:(git top [ "archive"; "--format=tar"; tree ]) "tar" [ "-x"; "-C"; copy ]);
  let blob (path, command) =
    match Proc.run "sh" [ "-c"; Printf.sprintf "cd %s && %s" (Filename.quote (Filename.concat copy a.prefix)) command ] with
    | Error f -> raise (Stop (sprintf "p8: nothing was moved. The derived file %s could not be rebuilt: %s said %s" path command (String.trim (if f.printed.err <> "" then f.printed.err else f.printed.out))))
    | Ok _ -> (path, Some (line top [ "hash-object"; "-w"; Filename.concat copy path ]))
  in
  let files = List.map blob rebuild in
  ignore (Proc.run "rm" [ "-rf"; copy ]);
  new_tree top tree files

let schematic_at a c = let text = git a.p.repo [ "cat-file"; "-p"; c ^ ":" ^ a.prefix ^ ".p8/schematic.json" ] in (text, Result.value (Jx.parse text) ~default:`Null)
let cards_of j = Jx.list j "cards"
let id c = Jx.str c "id"
let without_cards j keep = match j with `Assoc kv -> `Assoc (List.map (fun (k, v) -> if k = "cards" then (k, `List (List.filter keep (cards_of j))) else (k, v)) kv) | j -> j

(* The schematic of onto with the cards one commit drew added and the finished ones it took out gone, or None when
   that commit did more to the schematic than a cut does, or drew a card onto has another way. *)
let cards_kept a form onto =
  let was, mine = (snd (schematic_at a (form ^ "^")), snd (schematic_at a form)) and text, theirs = schematic_at a onto in
  let had, has = (List.map id (cards_of was), List.map id (cards_of mine)) in
  let added = List.filter (fun c -> not (List.mem (id c) had)) (cards_of mine) and gone = List.filter (fun c -> not (List.mem (id c) has)) (cards_of was) in
  let cut = added <> [] && without_cards mine (fun c -> not (List.mem c added)) = without_cards was (fun c -> not (List.mem c gone)) in
  let drawn_otherwise = List.exists (fun c -> List.exists (fun t -> id c = id t && c <> t) (cards_of theirs)) (added @ gone) in
  if not cut || drawn_otherwise || not (String.for_all (fun ch -> Char.code ch < 128) text) then None
  else
    let ids = List.map id (cards_of theirs) in
    let fresh = List.filter (fun c -> not (List.mem (id c) ids)) added in
    if fresh = [] then Some (String.trim (git ~stdin:text a.p.repo [ "hash-object"; "-w"; "--stdin" ])) else
    let cards = List.filter (fun c -> not (List.mem c gone)) (cards_of theirs @ fresh) in
    let second = match String.split_on_char '\n' text with _ :: s :: _ -> s | _ -> " " in
    let indent = max 1 (String.length second - String.length (String.trim second)) in
    let s = match theirs with `Assoc kv -> `Assoc (List.map (fun (k, v) -> if k = "cards" then (k, `List cards) else (k, v)) kv) | j -> j in
    Some (String.trim (git ~stdin:(Board_json.in_order indent s ^ "\n") a.p.repo [ "hash-object"; "-w"; "--stdin" ]))

(* A waiting commit's change, in the form it is replayed in, merged onto the trunk in Git alone: the tree, and the
   files that disagree. Cards both sides drew are kept; a derived file never disagrees: it is rebuilt from its sources. *)
let merge_tree a c form onto =
  let said = match Proc.run "git" [ "-C"; a.p.repo; "-c"; "core.quotePath=false"; "merge-tree"; "--write-tree"; "--name-only"; "--merge-base"; form ^ "^"; onto; form ] with
    | Ok o -> o.out
    | Error f when f.printed.out <> "" -> f.printed.out
    | Error f -> raise (Stop (sprintf "p8: nothing was moved. Git could not merge %s: %s" (short 8 c) (String.trim f.printed.err))) in
  let block = let rec cut i = if i + 1 >= String.length said then said else if said.[i] = '\n' && said.[i + 1] = '\n' then String.sub said 0 i else cut (i + 1) in cut 0 in
  match lines block with t :: n -> (t, List.sort_uniq compare n) | [] -> raise (Stop ("p8: nothing was moved. Git could not merge " ^ short 8 c))

let merged a c form onto =
  let top = a.p.repo in
  let tree, names = merge_tree a c form onto in
  let rebuild = derived a (List.sort compare (changed_by top c)) in
  let clash = List.filter (fun n -> not (List.mem_assoc n rebuild)) names in
  let schematic = a.prefix ^ ".p8/schematic.json" in
  let tree, clash = match if List.mem schematic clash then cards_kept a form onto else None with
    | Some both -> (new_tree top tree [ (schematic, Some both) ], List.filter (( <> ) schematic) clash)
    | None -> (tree, clash) in
  if clash <> [] then (new_tree top tree (List.filter_map (fun n -> if List.mem_assoc n rebuild then Some (n, blob_at top onto n) else None) names), clash)
  else ((if rebuild = [] then tree else rebuilt a tree rebuild), [])

(* Each waiting commit made again on top of the trunk, in order, with no shared file touched; one that disagrees takes
   the resolution an agent made of it, and without one the follow ends naming the way to make it. *)
let replayed a ~onto later =
  let replay (onto, made) c =
    let form = form_of a.p c ~agent:a.agent in
    let tree, clash = merged a c form onto in
    let tree, clash = if clash = [] then (tree, clash) else merged a c (disputed a.p c ~onto ~tree clash ~agent:a.agent ~now:a.now) onto in
    if clash <> [] then ignore (disputed a.p c ~onto ~tree clash ~agent:a.agent ~now:a.now);
    let next = commit_tree a.p.repo ~tree ~parent:onto c in
    (next, made @ [ next ])
  in
  snd (List.fold_left replay (onto, []) later)

type change = { path : string; mode : int; old : string option; blob : string option }

(* Every file that differs between what the workspace holds and what it will hold; a submodule is another's business. *)
let arriving top mine next =
  let none h = if String.for_all (( = ) '0') h then None else Some h in
  let rec go = function
    | meta :: path :: rest -> (
        match String.split_on_char ' ' (String.sub meta 1 (String.length meta - 1)) with
        | [ _; mode; old; blob; _ ] when mode <> "160000" -> { path; mode = int_of_string ("0o" ^ mode); old = none old; blob = none blob } :: go rest
        | _ -> go rest)
    | _ -> []
  in
  go (String.split_on_char '\000' (git top [ "diff-tree"; "-r"; "-z"; "--no-renames"; mine; next ]))

(* Every file a card in someone's hands has open, from the top, with the card and its holder. *)
let opened a =
  let scratch = Filename.concat a.p.git_dir "p8/scratch" in
  let live = match Board.cards a.p.repo ~project:a.p.schematic.name with Ok cs -> List.filter (fun (c : Card_types.card) -> c.status = Card_types.Doing) cs | Error e -> raise (Stop ("p8: " ^ e)) in
  let files (c : Card_types.card) =
    let book = Filename.concat scratch (c.id ^ ".json") in
    match if Sys.file_exists book then Jx.parse (Proc.read_file book) else Ok `Null with
    | Ok (`Assoc kv) -> List.map (fun (path, _) -> (a.prefix ^ path, (c.id, c.owner))) kv
    | _ -> []
  in
  List.concat_map files live

(* What the shared folder holds at each path, as Git would name it with its filters, none for no file. *)
let hashes top paths =
  let there = List.filter (fun p -> let f = Filename.concat top p in Sys.file_exists f && not (Sys.is_directory f)) paths in
  let found = if there = [] then [] else lines (git ~stdin:(String.concat "" (List.map (fun p -> Filename.concat top p ^ "\n") there)) top [ "hash-object"; "--stdin-paths" ]) in
  List.combine there found

(* One line for each arriving file a follow may not write: a card has it open, or the folder holds a version no commit has. *)
let in_the_way a found =
  let held = opened a and now = hashes a.p.repo (List.map (fun c -> c.path) found) in
  List.filter_map (fun c ->
      match List.assoc_opt c.path held with
      | Some (card, holder) -> Some (sprintf "%s: %s has it open on card %s" c.path (Option.value holder ~default:"an agent") card)
      | None -> let n = List.assoc_opt c.path now in if n = c.old || n = c.blob then None else Some (c.path ^ ": the shared folder holds a version that is not committed"))
    found

let record a body say = match Board.record ~follow:[ State.follower ~worked:[] a.p ] a.p.repo ~project:a.p.schematic.name { Board.author = "p8"; body; say } with
  | Ok _ -> () | Error e -> prerr_endline ("p8b: " ^ e)

let trailer top c key = match String.split_on_char ',' (line top [ "log"; "-1"; "--format=%(trailers:key=" ^ key ^ ",valueonly,separator=%x2C)"; c ]) with k :: _ when String.trim k <> "" -> Some (String.trim k) | _ -> None

(* The verdict of the tool's verifier on the replayed head, until the core verifies on its own. *)
let verified a head ~card ~since =
  let script = "import sys, json, dataclasses; sys.path.insert(0, sys.argv[1]); from p8lib.delivery.verifying import verified as v; c = sys.argv[3] or None; "
               ^ "print(); print(json.dumps(dataclasses.asdict(v('p8', sys.argv[2], c, tier='delivery', since=sys.argv[4]))))" in
  let said = match Proc.run "sh" [ "-c"; "cd \"$1\" && shift && exec python3 -c \"$@\""; "sh"; a.p.root; script; Filename.concat a.tool "tools"; head; Option.value card ~default:""; since ] with
    | Ok o -> o.out | Error f -> f.printed.out in
  let body, last = match List.rev (String.split_on_char '\n' (String.trim said)) with l :: rest -> (String.concat "\n" (List.rev rest), l) | [] -> ("", "") in
  print_string body;
  match Jx.parse last with
  | Ok j -> (Jx.str_opt j "failure", Jx.str j "detail", Option.value (Jx.float_opt j "secs") ~default:0., Jx.str j "summary")
  | Error _ -> (Some "the replayed content could not be verified", said, 0., "")

let short_float f = if Float.is_integer f then sprintf "%.1f" f else sprintf "%g" f

(* Move the trunk only to verified content, and record that verification for every card a replayed commit is of. *)
let vouched a ~since ~later ~made =
  let head = List.nth made (List.length made - 1) and top = a.p.repo in
  let events = match Ground.board_events a.p with Ok es -> es | Error e -> raise (Stop ("p8: " ^ e)) in
  let of_kind k = List.filter (fun (e : Git.event) -> e.kind = k) events in
  let named = List.filter_map (fun (e : Git.event) -> Jx.str_opt e.json "commit") (of_kind Git.Commit) in
  let heard = List.filter (fun c -> List.exists (fun n -> n <> "" && String.starts_with ~prefix:n c) named) later in
  let cards = if List.length heard = List.length later then List.sort_uniq compare (List.filter_map (fun c -> trailer top c "Card") later) else [] in
  let tree = tree_of top head in
  let summary, secs =
    if List.exists (fun (e : Git.event) -> Jx.str_opt e.json "tree" = Some tree) (of_kind Git.Verified) then ("the replayed content passed before", 0.)
    else (
      Printf.printf "the follow replayed %d local commits on the trunk as new content; verifying it before the trunk moves\n%!" (List.length made);
      match verified a head ~card:(match List.rev cards with c :: _ -> Some c | [] -> None) ~since with
      | Some f, detail, _, _ -> print_endline detail; raise (Stop (f ^ ". The replayed commits are not what was verified, so nothing was moved. Fix it with a commit, or in the resolution you made, then: p8 follow --agent " ^ Option.value a.agent ~default:"<you>"))
      | None, _, secs, summary -> (summary, secs)) in
  Printf.printf "the replayed content is verified: %s\n" summary;
  List.iter (fun card -> record a (Event_types.Verified { agent = "p8"; card = Some card; commit = short 8 head; tree; secs; summary; mode = Some "surface" }) (sprintf "p8 verified the work locally in %ss" (short_float secs))) cards;
  heard

(* Record each replayed commit the record named as a commit of its card, now that the trunk holds it. *)
let recorded a heard later made =
  List.iter2 (fun old next ->
      match trailer a.p.repo old "Card" with
      | Some card when List.mem old heard ->
          let agent = Option.value (trailer a.p.repo old "Agent") ~default:"p8" in
          let files = List.length (lines (git a.p.repo [ "diff-tree"; "-r"; "--no-commit-id"; "--name-only"; next ])) in
          record a (Event_types.Commit { agent; card; commit = short 7 next; files; waited = 0. }) (sprintf "%s committed %s on %s" agent (short 7 next) card)
      | _ -> ())
    later made

(* Put the local commits origin lacks on top of main on origin, and every file that changes into the shared folder
   in one step, all or nothing; main as it was is kept on a ref that is named, and the index follows. *)
let follow_main a ~mine ~theirs =
  let top = a.p.repo in
  let since = line top [ "merge-base"; mine; theirs ] and later = waiting top ~mine ~theirs in
  let made = replayed a ~onto:theirs later in
  let next = match List.rev made with m :: _ -> m | [] -> theirs in
  let heard = if made = [] then [] else vouched a ~since ~later ~made in
  let found = arriving top mine next in
  let landed () =
    (match in_the_way a found with
     | [] -> ()
     | bad -> List.iter print_endline bad;
         raise (Stop "p8: nothing was moved. Commit or put what is in hand, then follow. The trunk's files arrive all together or not at all. A card whose agent has stopped is handed back with p8 park <card> --open, which gives up what it held."));
    if not (is_ancestor top mine theirs) then Printf.printf "main as it was before this follow is kept at %s\n" (kept a.p mine);
    (match Landing.land_all { a.p with root = top } (List.map (fun c -> { Landing.path = c.path; blob = c.blob; mode = c.mode }) found) with Ok () -> () | Error e -> raise (Stop e));
    ignore (git top [ "update-ref"; "-m"; "p8 follow"; "HEAD"; next; mine ]);
    if found <> [] then ignore (git ~stdin:(String.concat "\000" (List.map (fun c -> ":(top,literal)" ^ c.path) found)) top [ "reset"; "-q"; "--pathspec-from-file=-"; "--pathspec-file-nul" ])
  in
  Landing.holding a.p "landing.lock" landed;
  recorded a heard later made;
  cleared a.p;
  record a (Event_types.Follow { onto = short 8 theirs; replayed = List.length later; files = List.length found }) ("the workspace followed main on origin to " ^ short 8 theirs);
  Printf.printf "main now sits on origin (%s) with %d local commits replayed on top. %d files arrived in the shared folder in one step.\n" (short 8 theirs) (List.length later) (List.length found)

let follow a =
  let top = a.p.repo in
  if not (Board_reach.has_origin top) then raise (Stop "p8: no origin to follow");
  ignore (git top [ "fetch"; "-q"; "origin"; "+refs/heads/main:refs/remotes/origin/main" ]);
  Landing.holding ~say:("follow", "the coordinator") a.p "commit.lock" (fun () ->
      let mine = line top [ "rev-parse"; "-q"; "--verify"; "HEAD^{commit}" ] and theirs = line top [ "rev-parse"; "-q"; "--verify"; "refs/remotes/origin/main^{commit}" ] in
      if mine = theirs || is_ancestor top theirs mine then (print_endline "main already holds everything on origin"; cleared a.p)
      else follow_main a ~mine ~theirs)

let main words =
  let rec opt k = function k' :: v :: _ when k' = k -> Some v | _ :: rest -> opt k rest | [] -> None in
  match Project.load (Option.value (opt "--project" words) ~default:".") with
  | Error e -> prerr_endline ("p8b: " ^ e); 2
  | Ok p -> (
      let prefix = String.trim (Result.value (Resolving.run p.root [ "rev-parse"; "--show-prefix" ]) ~default:"") in
      let now = Result.value (Clock.now ()) ~default:(Unix.gettimeofday ()) in
      try follow { p; agent = opt "--agent" words; tool = Option.value (opt "--tool" words) ~default:p.repo; prefix; now }; 0
      with Stop words -> flush stdout; prerr_endline words; 1)
