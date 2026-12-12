type t = {
  title : string;
  context : string;
  decision : string;
  consequences : string;
  alternatives : string;
  commit : string;
  time : float option;
}

let marker = "Decision:"
let headings = [ "Context"; "Decision"; "Consequences"; "Alternatives rejected" ]

let starts_with prefix s =
  let n = String.length prefix in
  String.length s >= n && String.sub s 0 n = prefix

let is_blank line = String.trim line = ""

let title_of line =
  if not (starts_with marker line) then None
  else
    let n = String.length marker in
    match String.trim (String.sub line n (String.length line - n)) with "" -> None | title -> Some title

let is_key_char c = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c = '-'

(* A trailer reads [Key: value]. A heading, a bullet and a sentence all fail on their first space or sign. *)
let is_trailer line =
  match String.index_opt line ':' with
  | None | Some 0 -> false
  | Some i ->
      let key = String.sub line 0 i in
      let rest = String.sub line (i + 1) (String.length line - i - 1) in
      String.for_all is_key_char key && starts_with " " rest && not (is_blank rest)

let rec drop_blank = function line :: rest when is_blank line -> drop_blank rest | lines -> lines

(* Takes lines newest first and removes every paragraph of trailers that ends them. *)
let rec drop_trailers reversed =
  let rec paragraph taken = function
    | line :: rest when not (is_blank line) -> paragraph (line :: taken) rest
    | rest -> (taken, rest)
  in
  let reversed = drop_blank reversed in
  match paragraph [] reversed with
  | [], _ -> reversed
  | lines, rest when List.for_all is_trailer lines -> drop_trailers rest
  | _ -> reversed

let heading_of line =
  let line = String.trim line in
  if not (starts_with "## " line) then None
  else
    let name = String.trim (String.sub line 3 (String.length line - 3)) in
    if List.mem name headings then Some name else None

(* (heading, text) for each of the four headings the block has. A heading given twice keeps its first text. *)
let sections lines =
  let close current found =
    match current with
    | Some (name, body) when not (List.mem_assoc name found) -> (name, String.trim (String.concat "\n" (List.rev body))) :: found
    | _ -> found
  in
  let step (current, found) line =
    match (heading_of line, current) with
    | Some name, _ -> (Some (name, []), close current found)
    | None, Some (name, body) -> (Some (name, line :: body), found)
    | None, None -> (None, found)
  in
  let current, found = List.fold_left step (None, []) lines in
  close current found

let rec from_marker = function
  | [] -> None
  | line :: rest -> ( match title_of line with Some title -> Some (title, rest) | None -> from_marker rest)

let short commit = if String.length commit > 7 then String.sub commit 0 7 else commit

let parse ?time ~commit message =
  match from_marker (String.split_on_char '\n' message) with
  | None -> None
  | Some (title, rest) ->
      let found = sections (List.rev (drop_trailers (List.rev rest))) in
      let section name = Option.value (List.assoc_opt name found) ~default:"" in
      Some
        {
          title;
          context = section "Context";
          decision = section "Decision";
          consequences = section "Consequences";
          alternatives = section "Alternatives rejected";
          commit = short commit;
          time;
        }

let texts d = List.combine headings [ d.context; d.decision; d.consequences; d.alternatives ]
let missing d = List.filter_map (fun (name, text) -> if text = "" then Some name else None) (texts d)
let of_commits commits = List.filter_map (fun (c : Git.commit) -> parse ~time:c.time ~commit:c.sha c.message) commits

let date time =
  let tm = Unix.gmtime time in
  Printf.sprintf "%04d-%02d-%02d" (tm.Unix.tm_year + 1900) (tm.Unix.tm_mon + 1) tm.Unix.tm_mday

let entry number d =
  let source = match d.time with Some time -> Printf.sprintf "Commit `%s`, %s" d.commit (date time) | None -> Printf.sprintf "Commit `%s`" d.commit in
  let section (name, text) = Printf.sprintf "### %s\n\n%s\n" name (if text = "" then "_Not recorded._" else text) in
  String.concat "\n" (Printf.sprintf "## %d. %s\n" number d.title :: (source ^ "\n") :: List.map section (texts d))

let chapter decisions =
  let intro = "Each decision is the description of a pull request, read from the message of its last commit. Oldest first.\n" in
  let body = match decisions with [] -> [ "History holds no decision yet.\n" ] | _ -> List.mapi (fun i d -> entry (i + 1) d) decisions in
  String.concat "\n" ("# Decisions\n" :: intro :: body)

type project = { name : string; root : string; prefixes : string list }

let holds root path = root = "" || path = root || starts_with (root ^ "/") path

(* The project with the deepest root that holds the path. *)
let owner projects path =
  let deeper best p = match best with Some b when String.length b.root >= String.length p.root -> best | _ -> Some p in
  List.fold_left deeper None (List.filter (fun p -> holds p.root path) projects)

let by_paths projects paths =
  match List.sort_uniq compare (List.filter_map (fun path -> Option.map (fun p -> p.name) (owner projects path)) paths) with
  | [ name ] -> Some name
  | _ -> None

let project_of ?(paths = []) projects id =
  let prefix = Clause.prefix id in
  let root () = Option.map (fun p -> p.name) (List.find_opt (fun p -> p.root = "") projects) in
  match List.filter (fun p -> List.mem prefix p.prefixes) projects with
  | [ p ] -> Some p.name
  | _ -> ( match by_paths projects paths with Some name -> Some name | None -> root ())
