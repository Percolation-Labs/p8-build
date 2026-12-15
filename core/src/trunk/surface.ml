(* What a change can break: the tests a commit or a delivery owes, read from the schematic it was made under, and the
   passes that already stand on the same content. *)

type tier = Commit | Delivery
type plan = { tests : string list; known : string list; keys : (string * string) list; reach : string list }

module S = Set.Make (String)

let is_test path =
  let name = Filename.basename path in
  String.starts_with ~prefix:"test_" name && Filename.check_suffix name ".py"

let folder_of path = match String.rindex_opt path '/' with Some i -> String.sub path 0 i | None -> ""

let under raw path =
  List.concat_map (fun m -> List.filter_map (fun h -> if String.starts_with ~prefix:(h ^ "/") path then Some (String.length h, Jx.str m "id") else None) (Jx.strings m "homes")) (Jx.list raw "modules")

(* Every module a file is claimed by: the ones that list it, or else those of the deepest home it sits under. *)
let owners raw path =
  match List.filter (fun m -> List.mem path (Jx.strings m "files")) (Jx.list raw "modules") with
  | _ :: _ as listed -> List.map (fun m -> Jx.str m "id") listed
  | [] -> let all = under raw path in let deepest = List.fold_left (fun b (n, _) -> max b n) 0 all in List.filter_map (fun (n, id) -> if n = deepest then Some id else None) all

let owner_of raw paths = List.filter_map (fun p -> match owners raw p with id :: _ -> Some (p, id) | [] -> None) paths

(* The module whose home holds a file, the deepest home winning, whatever module lists the file itself. *)
let home_of raw path = match List.sort (fun a b -> compare b a) (under raw path) with (_, id) :: _ -> Some id | [] -> None

let arrows raw = List.filter_map (function `List [ `String a; `String b ] -> Some (a, b) | _ -> None) (match Jx.field raw "arrows" with `List l -> l | _ -> [])
let users_of arrows mods = S.of_list (List.filter_map (fun (a, b) -> if S.mem b mods then Some a else None) arrows)

let reach_of arrows start =
  let rec go seen = function
    | [] -> seen
    | here :: todo ->
        let next = List.filter_map (fun (a, b) -> if a = here && not (S.mem b seen) then Some b else None) arrows in
        go (S.union seen (S.of_list next)) (List.sort_uniq compare next @ todo)
  in
  go start (S.elements start)

(* Each program the schematic names as a command of one word, with the module that owns it. *)
let programs raw =
  List.filter_map (fun t -> match String.split_on_char ' ' (Jx.str t "id") with [ "command"; p ] -> Some (p, Jx.str t "owner") | _ -> None) (Jx.list raw "things")

let owed tier touched arrows faced =
  match tier with Commit -> touched | Delivery -> S.union touched (users_of arrows (Option.value faced ~default:touched))

let support_of test files =
  let folder = folder_of test in
  let n = String.length folder in
  let above = List.filter_map (fun i -> if i = n || folder.[i] = '/' then Some (String.sub folder 0 i) else None) (List.init n (fun i -> i + 1)) in
  List.filter_map (fun (p, _) -> if List.mem (folder_of p) above && not (is_test p) then Some p else None) files

(* The name of one test on what it runs on: the test, then itself, what is beside and above it, every file of the
   modules it reaches and the core its clean copy builds p8b from. *)
let key_of test files module_of reach =
  let mine = S.of_list (test :: support_of test files) in
  let mine = List.fold_left (fun s (p, m) -> if S.mem m reach then S.add p s else s) mine module_of in
  let mine = List.fold_left (fun s (p, _) -> if String.starts_with ~prefix:"core/" p then S.add p s else s) mine files in
  Digest.to_hex (Digest.string (test ^ "\000" ^ String.concat "" (List.map (fun p -> p ^ " " ^ List.assoc p files ^ "\n") (S.elements mine))))

let driven raw declared =
  let whole = S.inter declared (S.of_list (List.map snd (programs raw))) in
  S.union declared (reach_of (arrows raw) whole)

let owes test m reach moved files declared =
  S.mem m reach || not (S.is_empty (S.inter declared reach)) || not (S.is_empty (S.inter moved (S.of_list (test :: support_of test files))))

type given = { files : (string * string) list; raw : Jx.t; known : string -> bool; declared : (string * string list) list; entry : string option }

let plan_for g reach moved =
  let module_of = owner_of g.raw (List.map fst g.files) in
  let declared t = S.of_list (Option.value (List.assoc_opt t g.declared) ~default:[]) in
  let homes = List.filter_map (fun (p, _) -> if is_test p then Option.map (fun m -> (p, m)) (home_of g.raw p) else None) g.files in
  let tests = List.sort compare (List.filter_map (fun (t, m) -> if owes t m reach moved g.files (driven g.raw (declared t)) then Some t else None) homes) in
  let entry = match Option.bind g.entry (fun e -> List.assoc_opt e module_of) with Some m -> S.singleton m | None -> S.empty in
  let start t = let h = List.assoc t homes in S.union (S.of_list [ h; Option.value (List.assoc_opt t module_of) ~default:h ]) (S.union entry (declared t)) in
  let keys = List.map (fun t -> (t, key_of t g.files module_of (reach_of (arrows g.raw) (start t)))) tests in
  let ran, stood = List.partition (fun t -> not (g.known (List.assoc t keys))) tests in
  { tests = ran; known = stood; keys; reach = S.elements reach }

let decide tier changed g faced =
  let touched = S.of_list (List.map snd (owner_of g.raw changed)) in
  plan_for g (owed tier touched (arrows g.raw) (Option.map S.of_list faced)) (S.of_list changed)

(* The modules a delivery gave a new face to: every module a changed file belongs to, but for a note, and an OCaml
   file kept on both sides with its .mli beside it. *)
let moved_faces raw changed ~head ~base =
  let hidden p = Filename.check_suffix p ".md" || (Filename.check_suffix p ".ml" && List.mem_assoc p head && List.mem_assoc p base && List.mem_assoc (p ^ "i") head) in
  List.sort_uniq compare (List.filter_map (fun (p, m) -> if hidden p then None else Some m) (owner_of raw changed))

let told plan summary =
  Printf.sprintf "%d test files run%s, %d passed before on the same content, owed by %s" (List.length plan.tests)
    (if summary = "" then "" else ": " ^ summary) (List.length plan.known) (match plan.reach with [] -> "no module" | r -> String.concat ", " r)

(* Where the plan is read: the top of the repository, the project's folder in it and the folders it lived in before,
   and this clone's own folder of what it keeps. *)
type repo = { top : string; prefix : string; former : string list; p8dir : string }

let local r path =
  let strip pre = if String.starts_with ~prefix:pre path then Some (String.sub path (String.length pre) (String.length path - String.length pre)) else None in
  match strip r.prefix with Some p -> Some p | None -> List.find_map strip r.former

let lines s = List.filter (( <> ) "") (String.split_on_char '\n' s)
let read r args = match Git.read r.top args with Ok out -> out | Error _ -> ""

let files_at r commit =
  List.filter_map (fun row -> match String.split_on_char '\t' row with
    | [ meta; path ] -> ( match (String.split_on_char ' ' meta, local r path) with [ _; _; blob ], Some p -> Some (p, blob) | _ -> None)
    | _ -> None) (lines (read r [ "ls-tree"; "-r"; "--full-tree"; commit ]))

let changed_between r base head =
  let span = match base with Some b -> [ b; head ] | None -> [ "--root"; head ] in
  List.filter_map (local r) (lines (read r ([ "diff-tree"; "-r"; "--no-commit-id"; "--name-only" ] @ span)))

let verify r rev = match String.trim (read r [ "rev-parse"; "-q"; "--verify"; rev ]) with "" -> None | found -> Some found

let base_of r tier head =
  match tier with
  | Commit -> verify r (head ^ "^")
  | Delivery when verify r "refs/remotes/origin/main" = None -> None
  | Delivery -> ( match String.trim (read r [ "merge-base"; "refs/remotes/origin/main"; head ]) with "" -> None | b -> Some b)

let schematic_at r commit = match Jx.parse (read r [ "show"; commit ^ ":" ^ r.prefix ^ ".p8/schematic.json" ]) with Ok j -> j | Error _ -> `Assoc []

(* The modules a test file declares on its first line, as [# covers: a, b]. *)
let covers text =
  let first = List.hd (String.split_on_char '\n' text) in
  match String.split_on_char ':' first with
  | "# covers" :: rest -> List.filter (( <> ) "") (List.map String.trim (String.split_on_char ',' (String.concat ":" rest)))
  | _ -> []

let declared_in r files =
  let tests = List.filter (fun (p, _) -> is_test p) files in
  let asked = String.concat "" (List.map (fun (_, b) -> b ^ "\n") tests) in
  let texts = match Proc.run ~stdin:asked "git" [ "-C"; r.top; "cat-file"; "--batch" ] with Ok o -> Git.parse_batch o.out | Error _ -> [] in
  List.mapi (fun i (p, _) -> (p, match List.nth_opt texts i with Some (Some t) -> covers t | _ -> [])) tests

let passed_file r = Filename.concat r.p8dir "verify-passed.json"
let passed_here r = match Jx.parse (try Proc.read_file (passed_file r) with Sys_error _ -> "") with Ok (`Assoc l) -> l | _ -> []

let remember r plan summary =
  let fresh = List.map (fun t -> (List.assoc t plan.keys, `String summary)) plan.tests in
  let kept = List.filter (fun (k, _) -> not (List.mem_assoc k fresh)) (passed_here r) in
  Proc.write_file (passed_file r) (Yojson.Safe.to_string (`Assoc (kept @ fresh)))

let given r ?entry ~known commit =
  let files = files_at r commit in
  { files; raw = schematic_at r commit; known; declared = declared_in r files; entry }

let planned r ?entry ?since tier head =
  let base = match since with Some _ -> since | None -> base_of r tier head in
  let passed = if since = None then passed_here r else [] in
  let g = given r ?entry ~known:(fun k -> List.mem_assoc k passed) head in
  let changed = changed_between r base head in
  let faced = match tier with Delivery -> Some (moved_faces g.raw changed ~head:g.files ~base:(match base with Some b -> files_at r b | None -> [])) | Commit -> None in
  decide tier changed g faced

let standing r ?entry m head =
  let passed = passed_here r in
  let g = given r ?entry ~known:(fun k -> List.mem_assoc k passed) head in
  let plan = plan_for g (S.singleton m) S.empty in
  let own = List.filter (fun t -> home_of g.raw t = Some m) (plan.known @ plan.tests) in
  match List.filter (fun t -> List.mem t plan.known) own with
  | t :: _ as kept when kept = own -> ( match List.assoc_opt (List.assoc t plan.keys) passed with Some (`String s) -> Some s | _ -> None)
  | _ -> None
