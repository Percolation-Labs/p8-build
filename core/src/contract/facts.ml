type import = { name : string; path : string option; fake : bool }
type func = { line : int; name : string; untyped : string list; return_typed : bool; lines : int; branches : int }

type source = {
  path : string;
  unparsed : string option;
  imports : import list;
  tests : int;
  functions : func list;
  literals : Ocaml_text.literal list;
  env : string list;
  said : string option;
  promises : (string * string) list option;
}

type text = { text_path : string; text_lines : int }
type t = { paths : string list; texts : text list; sources : source list; refused : string list }

let ( let* ) = Result.bind
let source path = { path; unparsed = None; imports = []; tests = 0; functions = []; literals = []; env = []; said = None; promises = None }

(* ---- what the core reads itself ---- *)

let ocaml path text =
  let read = Ocaml_text.read text and name = Filename.basename path in
  let a_test = String.starts_with ~prefix:"test_" name || String.ends_with ~suffix:"_test.ml" name in
  let func (f : Ocaml_text.func) = { line = f.first; name = f.name; untyped = []; return_typed = true; lines = f.lines; branches = f.branches } in
  { (source path) with literals = read.literals; env = read.env; functions = (if a_test then [] else List.map func (Ocaml_text.functions read)) }

let text path content =
  if String.contains content '\000' || not (String.is_valid_utf_8 content) then None
  else
    let newlines = String.fold_left (fun n c -> if c = '\n' then n + 1 else n) 0 content in
    Some { text_path = path; text_lines = (if content = "" || String.ends_with ~suffix:"\n" content then newlines else newlines + 1) }

(* ---- what a pack answers ---- *)

let need kind read j key = Option.to_result ~none:(Printf.sprintf "a %s in the facts has no %s: %s" kind key (Jx.to_line j)) (read j key)
let bool_opt j key = match Jx.field j key with `Bool b -> Some b | _ -> None

let rec all_ok = function
  | [] -> Ok []
  | Error e :: _ -> Error e
  | Ok x :: rest -> Result.map (fun xs -> x :: xs) (all_ok rest)

(* A list the pack does not send is not an empty list: a rule with no facts would pass everything. *)
let each kind read j key = match Jx.field j key with `List all -> all_ok (List.map read all) | _ -> Error (Printf.sprintf "a %s in the facts has no list of %s" kind key)

let import_of_json j =
  let* name = need "import" Jx.str_opt j "name" in
  let* fake = need "import" bool_opt j "fake" in
  Ok { name; path = Jx.str_opt j "path"; fake }

let func_of_json j =
  let* line = need "function" Jx.int_opt j "line" in
  let* name = need "function" Jx.str_opt j "name" in
  let* return_typed = need "function" bool_opt j "return_typed" in
  let* lines = need "function" Jx.int_opt j "lines" in
  let* branches = need "function" Jx.int_opt j "branches" in
  Ok { line; name; untyped = Jx.strings j "untyped"; return_typed; lines; branches }

let literal_of_json = function
  | `List [ `Int line; `String text ] -> Ok { Ocaml_text.line; text }
  | j -> Error ("a literal in the facts is not a line and a text: " ^ Jx.to_line j)

let source_of_json j =
  let* path = need "file" Jx.str_opt j "path" in
  let* imports = each "file" import_of_json j "imports" in
  let* tests = need "file" Jx.int_opt j "tests" in
  let* functions = each "file" func_of_json j "functions" in
  let* literals = each "file" literal_of_json j "literals" in
  Ok { path; unparsed = Jx.str_opt j "unparsed"; imports; tests; functions; literals; env = Jx.strings j "env"; said = Jx.str_opt j "said";
       promises = (match Jx.field j "promises" with `Assoc kv -> Some (List.filter_map (function k, `String v -> Some (k, v) | _ -> None) kv) | _ -> None) }

let of_json ~asked j =
  let* sources = each "response" source_of_json j "files" in
  match List.filter (fun p -> not (List.exists (fun (s : source) -> s.path = p) sources)) asked with
  | [] -> Ok sources
  | p :: _ as missing -> Error (Printf.sprintf "the pack said nothing of %d of the files it was asked about, %s first, so nothing can be judged on them" (List.length missing) p)

(* ---- gathering ---- *)

let is_file path = Sys.file_exists path && not (Sys.is_directory path)

let listed (p : Project.t) =
  let* out = Git.read p.root [ "ls-files"; "-z"; "--cached"; "--others"; "--exclude-standard" ] in
  let found = List.sort_uniq compare (List.filter (fun f -> f <> "") (String.split_on_char '\000' out)) in
  let inner = List.filter (fun folder -> folder <> "") (Git.roots_of_listing (String.concat "\n" found)) in
  let mine f = not (List.exists (fun folder -> String.starts_with ~prefix:(folder ^ "/") f) inner) in
  Ok (List.filter (fun f -> mine f && is_file (Filename.concat p.root f)) found)

(* The packs to ask and the files each reads. A file no installed pack reads is not a source: it is judged as text. *)
let asked ?pack (p : Project.t) paths =
  let packs = match Pack.packs_dir () with Some dir -> Pack.installed dir | None -> [] in
  let reads (k : Pack.t) = List.filter (fun f -> List.mem (Filename.extension f) k.extensions) paths in
  match match pack with Some name -> Some name | None -> p.config.pack with
  | Some name -> Result.map (fun k -> [ (k, reads k) ]) (Pack.choose ~name packs ~source_dir:p.root)
  | None when packs = [] -> Error "no language pack is installed beside p8b, so no source can be judged. Set P8_PACKS to the folder that holds them"
  | None -> Ok (List.map (fun k -> (k, reads k)) packs)

let ask (p : Project.t) folder (pack, files) =
  if files = [] then Ok []
  else
    let request = Pack.request ~files ~verb:"facts" ~root:folder ~repo:p.repo p.schematic p.config in
    Result.bind (Pack.call pack ~verb:"facts" request) (of_json ~asked:files)

let gather ?pack (p : Project.t) ~folder paths =
  let* packs = asked ?pack p paths in
  let* sources = all_ok (List.map (ask p folder) packs) in
  let read path =
    let content = Proc.read_file (Filename.concat folder path) in
    (text path content, if Filename.check_suffix path ".ml" then Some (ocaml path content) else None)
  in
  let own = List.map read paths in
  let sources = List.filter_map snd own @ List.concat sources in
  Ok { paths; texts = List.filter_map fst own; sources = List.sort (fun (a : source) (b : source) -> compare a.path b.path) sources; refused = [] }

let workflows (p : Project.t) paths =
  let flow f = String.starts_with ~prefix:".github/workflows/" f && (Filename.check_suffix f ".yml" || Filename.check_suffix f ".yaml") in
  let script = Option.map (fun dir -> Filename.concat (Filename.dirname dir) "ci/check-workflows.sh") (Pack.packs_dir ()) in
  match (List.filter flow paths, script) with
  | [], _ -> ([], [])
  | flows, Some script when Sys.file_exists script -> (
      match Proc.run "sh" ([ "-c"; "cd \"$1\" && shift && exec sh \"$@\""; "sh"; p.root; script ] @ flows) with
      | Ok _ -> ([], [])
      | Error f -> (List.filter (fun l -> String.trim l <> "") (String.split_on_char '\n' (f.printed.out ^ f.printed.err)), []))
  | flows, _ -> ([], [ Printf.sprintf "this copy of p8 does not carry ci/check-workflows.sh beside its packs, so none of the %d workflows was judged" (List.length flows) ])
