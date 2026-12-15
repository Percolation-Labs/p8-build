(* Verifying: one commit checked and tested in a clean copy of exactly itself, judged by that copy's own tool. *)

let sprintf = Printf.sprintf
let story_secs = 20.

type verdict = {
  failure : string option;
  detail : string;
  secs : float;
  summary : string;
}

let verdict ?(detail = "") ?(secs = 0.) failure = { failure; detail; secs; summary = "" }

let to_json v =
  `Assoc [ ("failure", Option.fold ~none:`Null ~some:(fun s -> `String s) v.failure); ("detail", `String v.detail); ("secs", `Float v.secs); ("summary", `String v.summary) ]

(* A verdict printed by a newer tool or an older one: a field this one does not know is passed over. *)
let verdict_of line =
  match Jx.parse line with
  | Ok (`Assoc _ as j) when Jx.field j "detail" <> `Null ->
      Some { failure = Jx.str_opt j "failure"; detail = Jx.str j "detail"; secs = Option.value (Jx.float_opt j "secs") ~default:0.; summary = Jx.str j "summary" }
  | _ -> None

let cpu () = let t = Unix.times () in t.Unix.tms_cutime +. t.Unix.tms_cstime
let lines s = List.filter (( <> ) "") (String.split_on_char '\n' s)
let last_lines n s = let l = lines s in List.filteri (fun i _ -> i >= List.length l - n) l
let said (o : Proc.output) = if String.trim o.out <> "" then String.trim o.out else String.trim o.err

(* A program run in a folder, with P8_OWED taken out of its environment and these words added to it. *)
let in_dir ?(env = []) dir prog args = Proc.run "env" ([ "-u"; "P8_OWED" ] @ env @ [ "sh"; "-c"; "cd \"$0\" && exec \"$@\""; dir; prog ] @ args)
let outcome = function Ok o -> (true, o) | Error (f : Proc.failure) -> (false, f.printed)

(* A word as a POSIX shell reads it, quoted only where it must be, as Python's shlex.quote does. *)
let quote w =
  let plain c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '@' | '%' | '+' | '=' | ':' | ',' | '.' | '/' | '-' -> true | _ -> false in
  if w <> "" && String.for_all plain w then w else "'" ^ String.concat "'\"'\"'" (String.split_on_char '\'' w) ^ "'"

let costly costs =
  let over = List.sort (fun (a, s) (b, t) -> compare (t, b) (s, a)) (List.filter (fun (_, s) -> s > story_secs) costs) in
  List.map (fun (t, s) -> sprintf "%s: %.1fs of processor, past the %.0fs a story may cost. Make the story cheaper, or split it." t s story_secs) over

let measured out v =
  match Jx.parse (try Proc.read_file out with Sys_error _ -> "") with
  | Ok (`Assoc raw) -> (
      match costly (List.filter_map (fun (t, r) -> Option.map (fun s -> (t, s)) (Jx.float_opt r "secs")) raw) with
      | slow :: _ as all when v.failure = None && slow <> "" ->
          { v with failure = Some (sprintf "p8: a test file cost more than %.0f seconds of processor, so this is not verified" story_secs); detail = String.concat "\n" all }
      | _ -> v)
  | _ -> v

(* The owed tests run by pytest, with the plugin beside the tool's entry that writes what each test file cost. *)
let tested ~tools ~python root tests =
  let cmd = String.concat " " (quote python :: [ "-B"; "-m"; "pytest"; "-q"; "-p"; "no:cacheprovider" ] @ List.map quote tests) in
  let out = Filename.temp_file "p8-calls-" ".json" in
  let traced = Sys.file_exists (Filename.concat tools "p8_calls.py") in
  let joined k sep mine = match Sys.getenv_opt k with Some old when old <> "" -> if k = "PYTHONPATH" then mine ^ sep ^ old else old ^ sep ^ mine | _ -> mine in
  let env = if traced then [ "PYTHONPATH=" ^ joined "PYTHONPATH" ":" tools; "PYTEST_PLUGINS=" ^ joined "PYTEST_PLUGINS" "," "p8_calls"; "P8_CALLS_OUT=" ^ out ] else [] in
  let began = cpu () in
  let ok, o = outcome (in_dir ~env root "sh" [ "-c"; cmd ]) in
  let secs = Float.round ((cpu () -. began) *. 100.) /. 100. in
  let v = if ok then { (verdict None ~secs) with summary = (match List.rev (lines (String.trim o.out)) with l :: _ -> l | [] -> "") }
    else verdict (Some (sprintf "p8: `%s` fails on the committed work, so this is not verified" cmd)) ~secs ~detail:(String.concat "\n" (last_lines 15 (said o))) in
  let v = measured out v in
  (try Sys.remove out with Sys_error _ -> ());
  v

(* The check is asked of the copy's own tool, which asks its own p8b, so a stricter check committed with the work
   judges that work and one lying uncommitted in the shared folder judges nobody's. *)
let judge ~tools ~python root =
  let owed = match Jx.parse (Option.value (Sys.getenv_opt "P8_OWED") ~default:"[]") with Ok (`List l) -> List.filter_map (function `String t -> Some t | _ -> None) l | _ -> [] in
  let entry = Filename.concat tools "p8.py" in
  let ok, o = outcome (if Sys.file_exists entry then in_dir root python [ "-B"; entry; "check" ] else in_dir root Sys.executable_name [ "check"; "--plain" ]) in
  if not ok then verdict (Some "p8: the schematic check fails on the committed work, so this is not verified") ~detail:(said o)
  else if owed = [] then verdict None
  else tested ~tools ~python root owed

(* p8b built from the commit's own core, kept under the tree of core/ it was built from, so a core that did not
   change costs a copy and no build. A core that does not build, or whose own tests fail, is not verified. *)
let bin = "_build/install/default/bin/p8b"

let build core kept =
  let tail (o : Proc.output) =
    let all = lines (said o) in
    match List.filteri (fun i _ -> i < 10) (List.filter (String.starts_with ~prefix:"FAIL") all) with [] -> String.concat "\n" (last_lines 15 (said o)) | f -> String.concat "\n" f in
  match Proc.run "dune" [ "build"; "--root"; core; "@install" ] with
  | Error { ending = Proc.Not_started _; _ } -> Some "p8: dune is not here, so the core of the committed work cannot be built and the stories cannot run with it"
  | Error f -> Some ("p8: the core of the committed work does not build, so this is not verified\n" ^ tail f.printed)
  | Ok _ when not (Sys.file_exists (Filename.concat core bin)) -> Some "p8: the core of the committed work does not build, so this is not verified\n"
  | Ok _ -> (
      match Proc.run "dune" [ "test"; "--root"; core ] with
      | Error f -> Some ("p8: the core's own tests fail on the committed work, so this is not verified\n" ^ tail f.printed)
      | Ok _ ->
          Proc.mkdir_p (Filename.dirname kept);
          Proc.write_file kept (Proc.read_file (Filename.concat core bin));
          Unix.chmod kept 0o755;
          None)

let built (r : Surface.repo) work head =
  match Git.read r.top [ "rev-parse"; "-q"; "--verify"; head ^ ":core" ] with
  | Error _ -> (None, 0.)
  | Ok tree ->
      let kept = Filename.concat r.p8dir (Filename.concat "core" (Filename.concat (String.trim tree) "p8b")) in
      let began = cpu () in
      let why = if Sys.file_exists kept then None else build (Filename.concat work "core") kept in
      if why = None then begin
        let place = Filename.concat work (Filename.concat "core" bin) in
        Proc.mkdir_p (Filename.dirname place);
        Proc.write_file place (Proc.read_file kept);
        Unix.chmod place 0o755
      end;
      (why, Float.round ((cpu () -. began) *. 100.) /. 100.)

(* The tool of the commit judges it: its own p8b, built from its own core, or the running one where it holds none. *)
let judged ~tools ~python work where tests =
  let own = Filename.concat work (Filename.concat "core" bin) in
  let p8b = if Sys.file_exists own then own else Sys.executable_name in
  let env = [ "P8_NO_RECORD=1"; "P8_OFFLINE=1"; "P8_OWED=" ^ Yojson.Safe.to_string (`List (List.map (fun t -> `String t) tests)) ] in
  let _, o = outcome (in_dir ~env where p8b [ "judge"; "--tools"; tools; "--python"; python ]) in
  match verdict_of (match List.rev (lines (String.trim o.out)) with l :: _ -> l | [] -> "") with
  | Some v -> v
  | None -> verdict (Some "p8: the committed tool could not judge the committed work, so this is not verified") ~detail:(if String.trim o.err <> "" then String.trim o.err else String.trim o.out)

(* The folder of the tool that judges a clean copy: the copy's own where the tool is kept in the repository and the
   commit holds it, else the running one. *)
let tool_for work ~tools ~own = match own with Some rel when Sys.file_exists (Filename.concat (Filename.concat work rel) "p8lib") -> Filename.concat work rel | _ -> tools

let clean_copy (r : Surface.repo) ~tools ~own ~python head tests =
  let work = Filename.temp_file "p8-verify-" "" in
  Sys.remove work;
  match Git.git r.top [ "worktree"; "add"; "-q"; "--detach"; work; head ] with
  | Error f -> verdict (Some ("p8: no clean copy of " ^ head ^ " could be made")) ~detail:(Proc.failure_line f)
  | Ok _ ->
      let where = if r.prefix = "" then work else Filename.concat work r.prefix in
      let v = match built r work head with
        | Some why, secs -> verdict (Some (List.hd (String.split_on_char '\n' why))) ~detail:why ~secs
        | None, secs -> let v = judged ~tools:(tool_for work ~tools ~own) ~python work where tests in { v with secs = Float.round ((v.secs +. secs) *. 100.) /. 100. } in
      ignore (Git.git r.top [ "worktree"; "remove"; "--force"; work ]);
      v

type asked = { project : string; head : string; tools : string; own : string option; python : string; entry : string option; tier : Surface.tier; since : string option; standing : string option; given : string list option }

let options =
  [ ("--project", fun a d -> { a with project = d }); ("--tools", fun a d -> { a with tools = d }); ("--own", fun a d -> { a with own = Some d }); ("--python", fun a p -> { a with python = p });
    ("--entry", fun a e -> { a with entry = Some e }); ("--since", fun a b -> { a with since = Some b }); ("--standing", fun a m -> { a with standing = Some m });
    ("--tests", fun a t -> { a with given = Some (String.split_on_char ',' t) }) ]

let rec parse a = function
  | [] when a.standing <> None -> Ok { a with head = (if a.head = "" then "HEAD" else a.head) }
  | [] -> if a.head = "" || a.tools = "" then Error "say which commit and which tool: p8b verify COMMIT --tools DIR" else Ok a
  | "--delivery" :: rest -> parse { a with tier = Surface.Delivery } rest
  | w :: v :: rest when List.mem_assoc w options -> parse ((List.assoc w options) a v) rest
  | w :: _ when String.starts_with ~prefix:"-" w || a.head <> "" -> Error ("unknown or incomplete option " ^ w)
  | head :: rest -> parse { a with head } rest

let repo dir =
  let ( let* ) = Result.bind in
  let* top = Git.toplevel dir in
  let* git_dir = Git.git_dir dir in
  let top = Unix.realpath top and root = Unix.realpath (Option.value (Schematic.find_root (Unix.realpath dir)) ~default:dir) in
  let prefix = if root = top then "" else String.sub root (String.length top + 1) (String.length root - String.length top - 1) ^ "/" in
  let former = match Jx.parse (try Proc.read_file (Filename.concat root ".p8/schematic.json") with Sys_error _ -> "") with Ok j -> Jx.strings j "moved_from" | Error _ -> [] in
  Ok { Surface.top; prefix; former; p8dir = Filename.concat (Unix.realpath git_dir) "p8" }

(* The verdict on one commit, as its clean copy gave it, with the plan's words, and the passes remembered. *)
let verified r a =
  match a.given with
  | Some tests -> clean_copy r ~tools:a.tools ~own:a.own ~python:a.python a.head tests
  | None ->
      let plan = Surface.planned r ?entry:a.entry ?since:a.since a.tier a.head in
      let v = clean_copy r ~tools:a.tools ~own:a.own ~python:a.python a.head plan.tests in
      let v = { v with summary = Surface.told plan v.summary } in
      if v.failure = None then Surface.remember r plan v.summary;
      v

(* As the core's commit, follow and done ask: [tool] judges where the copy holds no tool, with python3 from PATH. *)
let asked_of ~tool ~root (r : Surface.repo) head =
  let tools = try Unix.realpath (Filename.concat tool "tools") with Unix.Unix_error _ -> Filename.concat tool "tools" in
  let copy = String.starts_with ~prefix:(Filename.concat r.p8dir "tool/") tools in  (* a copy of the trunk's tool stands for tools/ *)
  let own = if copy then Some "tools" else if String.starts_with ~prefix:(r.top ^ "/") tools then Some (String.sub tools (String.length r.top + 1) (String.length tools - String.length r.top - 1)) else None in
  let entry = Option.bind own (fun o -> let p = o ^ "/p8.py" in if String.starts_with ~prefix:r.prefix p then Some (String.sub p (String.length r.prefix) (String.length p - String.length r.prefix)) else None) in
  let python = List.find_opt (fun d -> Sys.file_exists (Filename.concat d "python3")) (String.split_on_char ':' (Option.value (Sys.getenv_opt "PATH") ~default:"")) in
  { project = root; head; tools; own; python = Option.fold ~none:"python3" ~some:(fun d -> Filename.concat d "python3") python; entry; tier = Surface.Commit; since = None; standing = None; given = None }

let of_tool ~tool ~root ?since ?tests tier head =
  match repo root with
  | Error e -> verdict (Some ("p8: " ^ e))
  | Ok r -> verified r { (asked_of ~tool ~root r head) with tier; since; given = tests }

let standing_of ~tool ~root m =
  match repo root with Error _ -> None | Ok r -> Surface.standing r ?entry:(asked_of ~tool ~root r "HEAD").entry m "HEAD"

let usage = ("verify", "verify COMMIT --tools DIR [--own REL] [--python PY] [--entry PATH] [--delivery [--since BASE]] [--tests A,B] [--standing MODULE]: check and test a commit in a clean copy of exactly itself, judged by its own tool, running the tests its surface owes, or those given; the verdict is the last line, as JSON. Exit 0 verified, 1 not, 2 words")

let main words =
  match Result.bind (parse { project = "."; head = ""; tools = ""; own = None; python = "python3"; entry = None; tier = Surface.Commit; since = None; standing = None; given = None } words) (fun a -> Result.map (fun r -> (r, a)) (repo a.project)) with
  | Error e -> prerr_endline ("p8b: " ^ e); 2
  | Ok (r, { standing = Some m; entry; head; _ }) -> ( match Surface.standing r ?entry m head with Some s -> print_endline s; 0 | None -> 1)
  | Ok (r, a) ->
      let v = verified r a in
      print_endline (Yojson.Safe.to_string (to_json v));
      if v.failure = None then 0 else 1

let judge_main words =
  let rec go (tools, python, root) = function
    | "--tools" :: d :: rest -> go (d, python, root) rest
    | "--python" :: p :: rest -> go (tools, p, root) rest
    | "--project" :: d :: rest -> go (tools, python, d) rest
    | [] when tools <> "" -> Some (tools, python, root)
    | _ -> None
  in
  match go ("", "python3", Sys.getcwd ()) words with
  | None -> prerr_endline "p8b: judge --tools DIR [--python PY] [--project DIR], in the clean copy it judges"; 2
  | Some (tools, python, root) -> print_endline (Yojson.Safe.to_string (to_json (judge ~tools ~python root))); 0
