let num f = `Float f
let opt_num = function Some f -> `Float f | None -> `Null
let opt_str = function Some s -> `String s | None -> `Null

(* Keys in order of first appearance. *)
let distinct keys = List.rev (List.fold_left (fun acc k -> if List.mem k acc then acc else k :: acc) [] keys)

let agent_facts (trunk : Git.commit list) =
  List.map
    (fun a ->
      let times = List.filter_map (fun (c : Git.commit) -> if c.author = a then Some c.time else None) trunk in
      `Assoc
        [ ("fact", `String "agent"); ("agent", `String a); ("commits", `Int (List.length times));
          ("first", num (List.fold_left min infinity times)); ("last", num (List.fold_left max neg_infinity times)) ])
    (distinct (List.map (fun (c : Git.commit) -> c.author) trunk))

(* The events of each card, in the order the cards first appear and each card's own events in order. One pass over
   the events, so the facts cost the events and not cards times events. *)
let by_card (events : Git.event list) =
  let mine = Hashtbl.create 64 in
  let add order (e : Git.event) =
    match e.card with
    | None -> order
    | Some card -> (
        match Hashtbl.find_opt mine card with
        | Some seen ->
            seen := e :: !seen;
            order
        | None ->
            Hashtbl.add mine card (ref [ e ]);
            card :: order)
  in
  let order = List.rev (List.fold_left add [] events) in
  List.map (fun card -> (card, List.rev !(Hashtbl.find mine card))) order

let card_facts (events : Git.event list) =
  let first = function (e : Git.event) :: _ -> Some e | [] -> None in
  List.map
    (fun (card, mine) ->
      let on kind = List.filter (fun (e : Git.event) -> e.kind = kind) mine in
      let claim = first (on Git.Claim) and finish = first (List.rev (on Git.Done)) in
      let t e = Option.map (fun (e : Git.event) -> e.t) e in
      let secs = match (t claim, t finish) with Some a, Some b -> Some (Float.round ((b -. a) *. 1000.) /. 1000.) | _ -> None in
      `Assoc
        [ ("fact", `String "card"); ("card", `String card); ("agent", opt_str (Option.bind claim (fun e -> e.agent)));
          ("claimed", opt_num (t claim)); ("done", opt_num (t finish)); ("secs", opt_num secs);
          ("commits", `Int (List.length (on Git.Commit))) ])
    (by_card events)

let run_facts (events : Git.event list) =
  List.filter_map
    (fun (e : Git.event) ->
      let keep name keys = Some (`Assoc ([ ("fact", `String name); ("t", num e.t) ] @ List.map (fun k -> (k, Jx.field e.json k)) keys)) in
      match e.kind with
      | Git.Test -> keep "test_run" [ "agent"; "module"; "rc"; "secs" ]
      | Git.Check -> keep "check_run" [ "violations" ]
      | _ -> None)
    events

let build_facts (builds : Git.event list) =
  let keys = [ "commit"; "good"; "covered"; "broke"; "trace"; "first_bad"; "card"; "agent" ] in
  List.map (fun (e : Git.event) -> `Assoc ([ ("fact", `String "trunk_build"); ("t", num e.t) ] @ List.map (fun k -> (k, Jx.field e.json k)) keys)) builds

let facts ?(builds = []) ~trunk ~events () = agent_facts trunk @ card_facts events @ run_facts events @ build_facts builds

let path ~git_dir ~project =
  List.fold_left Filename.concat git_dir [ "p8"; "facts"; project ^ ".jsonl" ]

let trunk_path ~git_dir ~project = List.fold_left Filename.concat git_dir [ "p8"; "facts"; project ^ ".trunk.json" ]
let faults_path ~git_dir ~project = List.fold_left Filename.concat git_dir [ "p8"; "facts"; project ^ ".faults.json" ]

let write file facts =
  Proc.mkdir_p (Filename.dirname file);
  Proc.write_file file (String.concat "" (List.map (fun f -> Jx.to_line f ^ "\n") facts))

let ( let* ) = Result.bind

(* The facts from every history they are drawn from; the first read Git fails is the error. *)
let read (p : Project.t) =
  let name = p.schematic.name in
  let* builds = Git.read_events ~branch:"p8-builds" p.root ~project:name in
  let* trunk = Git.trunk p.root in
  let* events = Git.read_events p.root ~project:name in
  let* board = Git.lookup_ref p.root "p8-board" in
  Ok (facts ~builds ~trunk ~events (), board)

let stage (c : Registry.context) _ =
  let p = c.project in
  match read p with
  | Error e -> Stage.fail ("could not read the history: " ^ e)
  | Ok (facts, board) ->
      write (path ~git_dir:p.git_dir ~project:p.schematic.name) facts;
      let board = match board with None -> ", no board branch found" | Some _ -> "" in
      Stage.pass (Printf.sprintf "%d facts%s" (List.length facts) board)

(* The facts include the build the trunk stage has just looked at, and the book comes first to keep the printed order. *)
let () =
  Registry.register
    { name = "db"; after = [ "trunk"; "book" ]; summary = "rebuild the facts file from Git history"; options = []; flags = []; opt_in = false; raw = None;
      make = (fun c -> { Stage.name = "db"; gates = false; run = stage c }) }
