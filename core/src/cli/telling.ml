let ( let* ) = Result.bind
let sprintf = Printf.sprintf

let usage =
  [ ("who", "who <path>...: where each path falls: its module, the card that works in it and who holds the file. p8b who says so with --plain");
    ("hear", "hear [--kind KIND,KIND] [--to NAME] [--last N] [--json]: the messages of the record, oldest first, those to all among those to NAME, the last 20 when no N is given; with --json every one, or the last N, each as its event, one line of JSON");
    ("settings", "settings: every setting with its value, what it means and what enforces it");
    ("clauses", "clauses [module-or-prefix]: every live clause with its text, those no test names marked, and how many were superseded") ]

let knows = function "who" :: rest -> List.mem "--plain" rest | name :: _ -> List.mem_assoc name usage | [] -> false

(* Every command takes the project and, so that an agent can give its name to any of them, the agent. *)
let read name ~options words =
  let rec go opts rest = function
    | [] -> Ok (opts, List.rev rest)
    | k :: v :: more when List.mem k ("--project" :: "--agent" :: options) -> go ((k, v) :: opts) rest more
    | word :: _ when String.starts_with ~prefix:"-" word -> Error (sprintf "%s was not understood at %s. Ask: %s" name word (List.assoc name usage))
    | word :: more -> go opts (word :: rest) more
  in
  go [] [] words

(* ---- hear ---- *)

let message (e : Git.event) =
  let shown = [ "t"; "kind"; "project"; "agent"; "text" ] in
  let rest = match e.json with `Assoc fields -> List.filter (fun (k, _) -> not (List.mem k shown)) fields | _ -> [] in
  let at = Unix.gmtime e.t and agent = match e.agent with Some a when a <> "" -> a | _ -> "-" in
  sprintf "%02d:%02d:%02d %-9s %-9s %s %s" at.tm_hour at.tm_min at.tm_sec (Git.kind_name e.kind) agent (Jx.str e.json "text")
    (if rest = [] then "" else Board_json.line (`Assoc rest))

let hear (p : Project.t) ~json opts =
  let* last = match List.assoc_opt "--last" opts with None -> Ok (if json then max_int else 20) | Some n -> (
      match int_of_string_opt n with Some n when n > 0 -> Ok n | _ -> Error "--last takes a number of messages, 1 or more")
  in
  let of_kind (e : Git.event) = match List.assoc_opt "--kind" opts with None -> true | Some kinds -> List.mem (Git.kind_name e.kind) (String.split_on_char ',' kinds) in
  let to_them (e : Git.event) = match List.assoc_opt "--to" opts with None -> true | Some name -> List.mem (Jx.str e.json "to") [ name; "all" ] in
  let* events = Ground.board_events p in
  let heard = List.filter (fun e -> of_kind e && to_them e) events in
  let skip = List.length heard - last in
  let show (e : Git.event) = if json then Board_json.line e.json else message e in
  Ok (List.map show (List.filteri (fun i _ -> i >= skip) heard))

(* ---- settings ---- *)

let settings (p : Project.t) =
  let lines (s : Settings.t) rest =
    let* value = Settings.value p.config s in
    let* rest = rest in
    Ok (sprintf "%s = %s" s.key (Board_json.line value) :: ("    " ^ s.means) :: ("    enforced by: " ^ s.enforced) :: rest)
  in
  List.fold_right lines Settings.all (Ok [])

(* ---- clauses ---- *)

(* The prefix a name stands for: itself when a clause has it, or the one the schematic gives the module of that name. *)
let prefix_named (s : Schematic.t) name ids =
  let drawn = List.filter_map (fun (m : Schematic.module_) -> if m.prefix = "" then None else Some (m.id, m.prefix)) s.modules in
  let prefixes = List.sort_uniq compare (List.map Clause.prefix ids @ List.map snd drawn) in
  if List.mem name prefixes then Ok name
  else
    Option.to_result (List.assoc_opt name drawn)
      ~none:(sprintf "no module and no clause prefix is named %s.\nPrefixes: %s\nModules: %s" name (String.concat ", " prefixes)
               (String.concat ", " (List.sort compare (List.map fst drawn))))

(* The ids the tests name: in the docstrings of their functions, or for a language that has none, anywhere in the file.
   A scratch test gates nothing, so it guards no clause. *)
let guarded (p : Project.t) =
  let* out = Git.read p.root [ "ls-files"; "-z"; "--cached"; "--others"; "--exclude-standard" ] in
  let a_test f =
    let folders = List.tl (List.rev (String.split_on_char '/' f)) in
    (List.mem "test" folders || List.mem "tests" folders) && (not (String.starts_with ~prefix:"scratch_" (Filename.basename f)))
    && Facts.is_file (Filename.concat p.root f)
  in
  let files = List.filter a_test (String.split_on_char '\000' out) in
  let* facts = Facts.gather p ~folder:p.root files in
  let said = List.filter_map (fun (s : Facts.source) -> Option.map (fun said -> (s.path, said)) s.said) facts.sources in
  let text f = match List.assoc_opt f said with Some said -> said | None -> Proc.read_file (Filename.concat p.root f) in
  Ok (List.concat_map (fun f -> Clause.named_in (text f)) files)

let clauses (p : Project.t) name =
  let* (state : Clause.state) = Git.clauses p.root in
  let ids = List.map (fun (c : Clause.t) -> c.id) in
  let* prefix = match name with None -> Ok None | Some n -> Result.map Option.some (prefix_named p.schematic n (ids state.live @ ids state.dead)) in
  let mine (c : Clause.t) = match prefix with None -> true | Some prefix -> Clause.prefix c.id = prefix in
  let live = List.sort (fun (a : Clause.t) (b : Clause.t) -> compare a.id b.id) (List.filter mine state.live) in
  let* guarded = guarded p in
  let bare = List.filter (fun id -> not (List.mem id guarded)) (ids live) in
  let line (c : Clause.t) = sprintf "%-7s %s%s" c.id c.text (if List.mem c.id bare then "  [no test names it]" else "") in
  let within = Option.fold ~none:"" ~some:(( ^ ) " in ") prefix in
  let unguarded = if bare = [] then "" else sprintf ", %d named by no test" (List.length bare) in
  Ok (List.map line live @ [ sprintf "%d live, %d superseded%s%s" (List.length live) (List.length (List.filter mine state.dead)) within unguarded ])

(* ---- the commands ---- *)

let asked name words =
  let options = if name = "hear" then [ "--kind"; "--to"; "--last" ] else [] in
  let json = name = "hear" && List.mem "--json" words in
  let* opts, rest = read name ~options (List.filter (fun w -> w <> "--plain" && not (json && w = "--json")) words) in
  let on answer = Ok (fun () -> Result.bind (Project.load (Option.value (List.assoc_opt "--project" opts) ~default:".")) answer) in
  match (name, rest) with
  | "who", _ :: _ -> on (fun p -> Who.falls p rest)
  | "hear", [] -> on (fun p -> hear p ~json opts)
  | "settings", [] -> on settings
  | "clauses", ([] | [ _ ]) -> on (fun p -> clauses p (List.nth_opt rest 0))
  | _ -> Error ("say: " ^ List.assoc name usage)

let main = function
  | name :: words when List.exists (fun w -> w = "-h" || w = "--help") words -> print_endline (List.assoc name usage); 0
  | name :: words -> (
      match Result.map (fun answer -> answer ()) (asked name words) with
      | Ok (Ok lines) -> List.iter print_endline lines; 0
      | Ok (Error e) -> prerr_endline ("p8b: " ^ e); 1
      | Error e -> prerr_endline ("p8b: " ^ e); 2)
  | [] -> 2
