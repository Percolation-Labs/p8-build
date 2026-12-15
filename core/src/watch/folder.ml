type t = { edited : (string * string option) list; nested : string list }

let ( let* ) = Result.bind
let ours (p : Project.t) name = String.concat "/" [ p.git_dir; "p8"; name ]
let words out = List.filter (( <> ) "") (String.split_on_char '\000' out)

(* An entry is two letters, a space and the path. After a move or a copy the old path is an entry of its own. *)
let changed ~prefix out =
  let rec paths = function
    | entry :: rest when String.length entry > 3 -> (
        let path = String.sub entry 3 (String.length entry - 3) in
        match rest with
        | old :: rest when String.contains "RC" entry.[0] || String.contains "RC" entry.[1] -> old :: path :: paths rest
        | _ -> path :: paths rest)
    | _ -> []
  in
  let local path = if String.starts_with ~prefix path then Some (String.sub path (String.length prefix) (String.length path - String.length prefix)) else None in
  let once seen path = if List.mem path seen then seen else path :: seen in
  List.rev (List.fold_left once [] (List.filter_map local (paths (words out))))

let within path folder = String.starts_with ~prefix:(folder ^ "/") path
let is_file path = Sys.file_exists path && not (Sys.is_directory path)

(* The content is named as it lies there, with no filter of Git's, as the tool names what it puts. *)
let contents (p : Project.t) paths =
  let there = List.filter (fun path -> is_file (Filename.concat p.root path)) paths in
  let named = function
    | [] -> Ok []
    | _ ->
        let stdin = String.concat "" (List.map (fun path -> Filename.concat p.root path ^ "\n") there) in
        let said = Proc.run ~stdin "git" [ "-C"; p.root; "hash-object"; "--no-filters"; "--stdin-paths" ] in
        Result.map_error Proc.failure_line (Result.map (fun (o : Proc.output) -> List.combine there (String.split_on_char '\n' (String.trim o.out))) said)
  in
  Result.map (fun names -> List.map (fun path -> (path, List.assoc_opt path names)) paths) (named there)

(* A file of the tool's own folder that is JSON, or nothing when there is none or a command stopped halfway left it. *)
let kept p name = match Jx.parse (Proc.read_file (ours p name)) with Ok j -> j | Error _ | (exception Sys_error _) -> `Null

let index (p : Project.t) =
  match Unix.stat (Filename.concat p.git_dir "index") with
  | { st_mtime; st_size; _ } -> Printf.sprintf "%.6f-%d" st_mtime st_size
  | exception Unix.Unix_error _ -> ""

(* Read with no start of Git, since every event asks. Before the first commit there is no trunk to name. *)
let standing (p : Project.t) = match Board_git.tip p.repo "HEAD" with Ok (Some head) -> head ^ " " ^ index p | Ok None | Error _ -> " " ^ index p

let name_json = function Some name -> `String name | None -> `Null

(* Two commands may keep a read at once, so each writes a file of its own name before it takes the place. *)
let keep p at t =
  let edited = `Assoc (List.map (fun (path, now) -> (path, name_json now)) t.edited) in
  let nested = `List (List.map (fun folder -> `String folder) t.nested) in
  Proc.mkdir_p (ours p "");
  let beside = Filename.temp_file ~temp_dir:(ours p "") "ground-" "" in
  Proc.write_file beside (Jx.to_line (`Assoc [ ("at", `String at); ("edited", edited); ("nested", nested) ]));
  Sys.rename beside (ours p "ground.json")

(* Where the trunk and the index stand is taken after git status, which may write the index as it reads it. *)
let now (p : Project.t) =
  let prefix = if p.root = p.repo then "" else String.sub p.root (String.length p.repo + 1) (String.length p.root - String.length p.repo - 1) ^ "/" in
  let* status = Git.read p.root [ "status"; "--porcelain"; "-z"; "-uall" ] in
  let* listed = Git.read p.root [ "ls-files"; "-z"; "--cached"; "--others"; "--exclude-standard"; "--"; ":(glob)**/.p8/schematic.json" ] in
  let nested = List.filter (( <> ) "") (Git.roots_of_listing (String.concat "\n" (words listed))) in
  let* found = contents p (List.filter (fun path -> not (List.exists (within path) nested)) (changed ~prefix status)) in
  let written = kept p "written.json" in
  let by_command (path, now) = now <> None && Jx.str_opt written path = now in
  let t = { edited = List.filter (fun file -> not (by_command file)) found; nested } in
  keep p (standing p) t;
  Ok t

let read p ~fresh =
  let held = if fresh then `Null else kept p "ground.json" in
  match (Jx.str_opt held "at", Jx.field held "edited") with
  | Some then_, `Assoc edited when then_ = standing p ->
      Ok { edited = List.map (fun (path, _) -> (path, Jx.str_opt (`Assoc edited) path)) edited; nested = Jx.strings held "nested" }
  | _ -> now p

let put_by p ~card (path, now) =
  match Jx.field (kept p ("scratch/" ^ card ^ ".json")) path with
  | `Null -> false
  | opened -> Jx.str_opt opened "put" = Some (Option.value now ~default:"gone")
