type tool = { p8 : string list; p8b : string }

type t = {
  dir : string;
  origin : string;
  trunk : string;
  clones : (string * string) list;
  clock_file : string;
  founding : string;
  project : string;
  tool : tool;
}

let ( let* ) = Result.bind
let project_name = "project"

let tool ~repo = { p8 = [ "python3"; Filename.concat (Filename.concat repo "tools") "p8.py" ]; p8b = Sys.executable_name }

(* Anything in the machine's environment that would send Git or the tool somewhere other than the agent's clone. *)
let foreign entry =
  List.exists (fun p -> String.starts_with ~prefix:p entry) [ "GIT_"; "P8_OFFLINE="; "P8_CLOCK="; "P8_NO_RECORD="; "PATH=" ]

let identity =
  [ "GIT_CONFIG_COUNT=3"; "GIT_CONFIG_KEY_0=user.name"; "GIT_CONFIG_VALUE_0=design"; "GIT_CONFIG_KEY_1=user.email";
    "GIT_CONFIG_VALUE_1=design@p8.local"; "GIT_CONFIG_KEY_2=receive.autogc"; "GIT_CONFIG_VALUE_2=false" ]

let base_env p8b =
  let path = Filename.dirname p8b ^ ":" ^ Option.value (Sys.getenv_opt "PATH") ~default:"/usr/bin:/bin" in
  List.filter (fun e -> not (foreign e)) (Array.to_list (Unix.environment ())) @ identity @ [ "PATH=" ^ path ]

let env w (clock : Scenario.clock) ~offline =
  let clocked = match clock with Virtual -> [ "P8_CLOCK=" ^ w.clock_file ] | Real -> [] in
  Array.of_list (base_env w.tool.p8b @ clocked @ if offline then [ "P8_OFFLINE=1" ] else [])

let run tool ~dir argv =
  let env = Array.of_list (base_env tool.p8b) in
  match Scenario_spawn.run ~dir ~env argv with
  | Error e -> Error e
  | Ok { code = Exited 0; output } -> Ok output
  | Ok { output; _ } -> Error (Printf.sprintf "%s in %s failed: %s" (String.concat " " argv) dir (String.trim output))

let set_path json path value =
  let rec go json = function
    | [] -> value
    | key :: rest ->
        let fields = match json with `Assoc fs -> fs | _ -> [] in
        let inner = Option.value (List.assoc_opt key fields) ~default:(`Assoc []) in
        `Assoc ((key, go inner rest) :: List.remove_assoc key fields)
  in
  go json path

let edit_json path change =
  let* json = Jx.parse (Proc.read_file path) in
  Ok (Proc.write_file path (Yojson.Safe.pretty_to_string (change json) ^ "\n"))

let settings (s : Scenario.t) json =
  let one json (key, value) =
    let v = match Jx.parse value with Ok v -> v | Error _ -> `String value in
    set_path json (String.split_on_char '.' key) v
  in
  List.fold_left one (set_path json [ "delivery"; "pull_requests" ] (`Bool false)) s.settings

(* The module whose home holds a path: demo/<module>/... *)
let owner path = match String.split_on_char '/' path with _ :: m :: _ :: _ -> Some m | _ -> None

(* Each derived file in the entry of the module whose home holds it, with the command that rebuilds it. *)
let derive (s : Scenario.t) json =
  let entry (m : Yojson.Safe.t) =
    let mine id = List.filter (fun (d : Scenario.derived) -> owner d.path = Some id) s.derived in
    match m with
    | `Assoc kv -> (
        match List.assoc_opt "id" kv with
        | Some (`String id) -> (
            match mine id with
            | [] -> m
            | ds -> `Assoc (kv @ [ ("derived", `Assoc (List.map (fun (d : Scenario.derived) -> (d.path, `String d.command)) ds)) ]))
        | Some _ | None -> m)
    | other -> other
  in
  match json with
  | `Assoc kv -> `Assoc (List.map (fun (k, v) -> match (k, v) with "modules", `List ms -> (k, `List (List.map entry ms)) | _ -> (k, v)) kv)
  | other -> other

let drawing (s : Scenario.t) json =
  let card (c : Scenario.card) =
    `Assoc [ ("id", `String c.id); ("module", `String (List.hd c.surface)); ("title", `String c.id);
             ("surface", `List (List.map (fun m -> `String m) c.surface)) ]
  in
  let arrows = List.map (fun (a, b) -> `List [ `String a; `String b ]) s.arrows in
  derive s (set_path (set_path json [ "cards" ] (`List (List.map card s.cards))) [ "arrows" ] (`List arrows))

(* Every module starts built, so a card that changes one closes on its contract tests; a scenario's own file wins. *)
let built (s : Scenario.t) =
  let impl m = ("demo/" ^ m ^ "/_impl/__init__.py", "\"\"\"Built at the founding.\"\"\"\n\n\ndef build() -> object:\n    return None\n") in
  List.filter (fun (p, _) -> not (List.mem_assoc p s.files)) (List.map impl s.modules) @ s.files

let write_files root (s : Scenario.t) =
  List.iter
    (fun (path, text) ->
      let full = Filename.concat root path in
      Proc.mkdir_p (Filename.dirname full);
      Proc.write_file full text)
    (built s)

let found tool (s : Scenario.t) dir =
  let root = Filename.concat dir project_name in
  let* _ = run tool ~dir (tool.p8 @ [ "init"; project_name; "--package"; "demo"; "--modules"; String.concat "," s.modules ]) in
  let* () = edit_json (Filename.concat root ".p8/schematic.json") (drawing s) in
  let* () = edit_json (Filename.concat root ".p8/config.json") (settings s) in
  write_files root s;
  let git args = run tool ~dir:root ("git" :: args) in
  let* _ = git [ "add"; "-A" ] in
  let* _ = git [ "commit"; "-q"; "-m"; "design: " ^ s.id ] in
  let* _ = run tool ~dir ("git" :: [ "init"; "-q"; "--bare"; "-b"; "main"; "origin.git" ]) in
  let* _ = git [ "remote"; "add"; "origin"; Filename.concat dir "origin.git" ] in
  let* _ = git [ "push"; "-q"; "origin"; "main" ] in
  let* _ = run tool ~dir:root (tool.p8 @ [ "init-board" ]) in
  let* _ = run tool ~dir:root (tool.p8 @ [ "sync" ]) in
  Result.map String.trim (git [ "rev-parse"; "HEAD" ])

let clone tool dir name =
  let* _ = run tool ~dir [ "git"; "clone"; "-q"; "origin.git"; name ] in
  Ok (name, Filename.concat dir name)

let rec clones tool dir acc = function
  | [] -> Ok (List.rev acc)
  | name :: rest ->
      let* c = clone tool dir name in
      clones tool dir (c :: acc) rest

let make tool (s : Scenario.t) ~now =
  let* dir = Result.map String.trim (run tool ~dir:(Filename.get_temp_dir_name ()) [ "mktemp"; "-d"; "-t"; "p8scn-XXXXXX" ]) in
  let clock_file = Filename.concat dir "clock" in
  Proc.write_file clock_file (Printf.sprintf "%.3f\n" now);
  let* founding = found tool s dir in
  let* made = clones tool dir [] ("harness" :: Scenario.agents s) in
  Ok { dir; origin = Filename.concat dir "origin.git"; trunk = List.assoc "harness" made; clones = List.remove_assoc "harness" made;
       clock_file; founding; project = project_name; tool }

let run_in w ~dir argv = run w.tool ~dir argv

let clone_of w agent = Option.value (List.assoc_opt agent w.clones) ~default:w.trunk

let remove w = ignore (Scenario_spawn.run ~dir:"/" ~env:(Unix.environment ()) [ "rm"; "-rf"; w.dir ])
