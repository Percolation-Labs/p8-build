open Resolving

let printf = Printf.printf

type entry = { base : string option; put : string option }

let gone = "gone"
let space (p : Project.t) card = Filename.concat p.git_dir ("p8/scratch/" ^ card)
let lexists f = match Unix.lstat f with _ -> true | exception Unix.Unix_error _ -> false

(* A new empty folder under [inside], for one command's own use. *)
let fresh_dir inside prefix =
  let f = Filename.temp_file ~temp_dir:inside prefix "" in
  Sys.remove f; Unix.mkdir f 0o700; f
let opt = function `String s -> Some s | _ -> None
let js = function Some s -> `String s | None -> `Null

let read p card =
  let f = space p card ^ ".json" in
  match if Sys.file_exists f then Jx.parse (Proc.read_file f) else Ok (`Assoc []) with
  | Ok (`Assoc kv) -> List.map (fun (path, o) -> (path, { base = opt (Jx.field o "base"); put = opt (Jx.field o "put") })) kv
  | _ -> raise (Stop (sprintf "p8: the list of files card %s has open cannot be read: %s" card f))

let keep p card book =
  Proc.mkdir_p (Filename.dirname (space p card));
  let one (path, e) = (path, `Assoc [ ("base", js e.base); ("put", js e.put) ]) in
  Proc.write_file (space p card ^ ".json") (Board_json.in_order 1 (`Assoc (List.map one (List.sort compare book))))

let hashes root paths =
  let file p = let f = Filename.concat root p in Sys.file_exists f && not (Sys.is_directory f) in
  let there = List.filter file paths in
  let said = if there = [] then [] else lines (git ~stdin:(String.concat "" (List.map (fun p -> Filename.concat root p ^ "\n") there)) root [ "hash-object"; "--stdin-paths"; "--no-filters" ]) in
  let found = List.combine there said in
  List.map (fun p -> (p, List.assoc_opt p found)) paths

let written (p : Project.t) =
  let f = Filename.concat p.git_dir "p8/written.json" in
  match if Sys.file_exists f then Jx.parse (Proc.read_file f) else Ok `Null with
  | Ok (`Assoc kv) -> List.filter_map (fun (k, v) -> Option.map (fun h -> (k, h)) (opt v)) kv
  | _ -> []

let copy_in p card path =
  let there = Filename.concat (space p card) path and shared = Filename.concat p.root path in
  if lexists there then
    printf "%s: you wrote this file before you opened it, so yours is kept and the shared one was not copied over it. A put replaces the shared one with yours: compare it with %s first.\n" path shared
  else (Proc.mkdir_p (Filename.dirname there); Proc.write_file there (Proc.read_file shared); Unix.chmod there (Unix.stat shared).st_perm)

(* Out of the scratch space: a copy the trunk holds goes, and any other is moved to <card>.dropped, never deleted. *)
let set_aside home path =
  let full = Filename.concat home path in
  let rec next n =
    let aside = Filename.concat (home ^ if n = 1 then ".dropped" else sprintf ".dropped.%d" n) path in
    match Proc.mkdir_p (Filename.dirname aside) with
    | exception (Unix.Unix_error _ | Sys_error _) -> next (n + 1)
    | () when not (lexists aside) || (Proc.read_file full = Proc.read_file aside) -> Unix.rename full aside; Some aside
    | () -> next (n + 1)
  in
  if lexists full then next 1 else None

let clear ?(bases = []) (p : Project.t) card paths =
  let home = space p card in
  let plain = List.filter (fun f -> let full = Filename.concat home f in not (String.contains f '\n') && not (lexists full && (Unix.lstat full).st_kind = Unix.S_LNK)) paths in
  let tree = String.split_on_char '\000' (if plain = [] then "" else Result.value (run p.root [ "ls-tree"; "-r"; "-z"; "HEAD" ]) ~default:"") in
  let trunk = List.filter_map (fun l -> match String.index_opt l '\t' with Some i -> Some (String.sub l (i + 1) (String.length l - i - 1), List.nth (String.split_on_char ' ' (String.sub l 0 i)) 2) | None -> None) tree in
  let now = hashes home plain in
  let once f blob = Result.value (run p.root [ "log"; "-1"; "--format=%h"; "--find-object=" ^ blob; "HEAD"; "--"; f ]) ~default:"" <> "" in
  let held f = match List.assoc_opt f now with
    | Some (Some h) -> Some h = List.assoc_opt f trunk || (Some (Some h) = List.assoc_opt f bases && once f h)
    | _ -> false in
  let moved = List.filter_map (fun f -> if held f then (Unix.unlink (Filename.concat home f); None) else Option.map (fun a -> (f, a)) (set_aside home f)) paths in
  if moved <> [] then begin
    printf "kept: %d files in the scratch space of %s hold what the trunk does not, so they were moved and not deleted:\n" (List.length moved) card;
    List.iter (fun (f, a) -> printf "  %s, now at %s\n" f a) moved
  end

(* Every file under a folder, a link to a folder among them, by its path in the folder. *)
let rec files_in home rel =
  let here = Filename.concat home rel in
  List.concat_map (fun n ->
      let r = if rel = "" then n else Filename.concat rel n in
      let full = Filename.concat home r in
      if (Unix.lstat full).st_kind = Unix.S_DIR then files_in home r else [ r ])
    (List.sort compare (Array.to_list (try Sys.readdir here with Sys_error _ -> [||])))

let release p card =
  let book = read p card and home = space p card in
  clear ~bases:(List.map (fun (f, e) -> (f, e.base)) book) p card (List.sort compare (files_in home ""));
  let rec prune d = List.iter (fun n -> let f = Filename.concat d n in if (Unix.lstat f).st_kind = Unix.S_DIR then prune f) (try Array.to_list (Sys.readdir d) with Sys_error _ -> []); (try Unix.rmdir d with Unix.Unix_error _ -> ()) in
  prune home;
  if Sys.file_exists (home ^ ".json") then Sys.remove (home ^ ".json");
  List.sort compare (List.map fst book)
