open Resolving

module S = Set.Make (String)

let local prefix path = if String.starts_with ~prefix path then Some (String.sub path (String.length prefix) (String.length path - String.length prefix)) else None

let changed_between top prefix base head =
  List.filter_map (local prefix) (lines (git top [ "diff-tree"; "-r"; "--no-commit-id"; "--name-only"; base; head ]))

let owner s path = match Ownership.owners s path with m :: _ -> Some m | [] -> None
let owned s paths = S.of_list (List.filter_map (owner s) paths)
let users_of arrows mods = S.of_list (List.filter_map (fun (a, b) -> if S.mem b mods then Some a else None) arrows)

let meeting arrows ours theirs =
  S.union (S.inter theirs (S.union ours (users_of arrows ours))) (S.filter (fun m -> not (S.is_empty (S.inter (users_of arrows (S.singleton m)) ours))) theirs)

(* The modules the Python files among these paths import from, as the commit holds them, read by the Python pack. *)
let imported (p : Project.t) s prefix commit paths =
  let py = List.filter (fun f -> Filename.check_suffix f ".py") paths in
  let held = List.filter (fun f -> match run p.repo [ "cat-file"; "-e"; commit ^ ":" ^ prefix ^ f ] with Ok _ -> true | Error _ -> false) py in
  let pack = Option.bind (Pack.packs_dir ()) (fun d -> List.find_opt (fun (k : Pack.t) -> List.mem ".py" k.extensions) (Pack.installed d)) in
  match pack with
  | None -> S.empty
  | Some _ when held = [] -> S.empty
  | Some pack ->
      let dir = Ledger.fresh_dir (Filename.get_temp_dir_name ()) "p8-imports-" in
      List.iter (fun f -> let there = Filename.concat dir f in Proc.mkdir_p (Filename.dirname there); Proc.write_file there (git p.repo [ "cat-file"; "blob"; commit ^ ":" ^ prefix ^ f ])) held;
      let said = Pack.call pack ~verb:"facts" (Pack.request ~files:held ~verb:"facts" ~root:dir ~repo:dir p.schematic p.config) in
      ignore (Sys.command (Filename.quote_command "rm" [ "-rf"; dir ]));
      let names = match said with Ok j -> List.concat_map (fun f -> List.map (fun i -> Jx.str i "name") (Jx.list f "imports")) (Jx.list j "files") | Error _ -> [] in
      owned s (List.map (fun n -> String.map (fun c -> if c = '.' then '/' else c) n ^ ".py") names)

let met (p : Project.t) ~prefix ~base ~mine ~trunk =
  let text = match run p.repo [ "show"; trunk ^ ":" ^ prefix ^ ".p8/schematic.json" ] with Ok t -> t | Error _ -> "" in
  match Schematic.of_string ~default_name:p.schematic.name text with
  | Error _ -> []
  | Ok s ->
      let pair = function `List [ `String a; `String b ] -> Some (a, b) | _ -> None in
      let arrows = List.filter_map pair (Jx.list s.raw "arrows") in
      let ours = changed_between p.repo prefix base mine and theirs = changed_between p.repo prefix base trunk in
      let a = owned s ours and b = owned s theirs in
      let both = meeting arrows a b in
      let seen = S.union (S.inter (imported p s prefix mine ours) b) (S.inter (imported p s prefix trunk theirs) a) in
      let say what set = if S.is_empty set then [] else [ what ^ String.concat ", " (S.elements set) ] in
      say "both changed or one uses the other: " both @ say "a changed file imports from what the other side changed: " seen
