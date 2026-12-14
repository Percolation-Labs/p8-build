type finding = { object_ : string; said : string }
type verdict = Sound of string list | No_board | Corrupt of finding list | Unchecked of string

let refs = [ "refs/heads/p8-board"; "refs/heads/p8-now"; "refs/remotes/origin/p8-board"; "refs/remotes/origin/p8-now" ]

let tips listing =
  String.split_on_char '\n' listing
  |> List.filter_map (fun l ->
         match String.split_on_char ' ' (String.trim l) with [ sha; name ] -> Some (name, sha) | _ -> None)

let is_hex c = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')

let words line =
  let b = Buffer.create 64 and out = ref [] in
  let flush () = if Buffer.length b > 0 then (out := Buffer.contents b :: !out; Buffer.clear b) in
  String.iter (fun c -> if is_hex c then Buffer.add_char b c else flush ()) line;
  flush ();
  List.rev !out

(* An object is named in a line either as a whole hash, or by the path of its loose file, objects/xx/yyyy..., when
   what Git found there hashes to something else: the name readers ask for is the path's, not the content's. *)
let in_path line =
  let key = "objects/" in
  let n = String.length line and k = String.length key in
  let rec last i found =
    if i + k > n then found else last (i + 1) (if String.sub line i k = key then Some (i + k) else found)
  in
  match last 0 None with
  | Some i when i + 41 <= n && line.[i + 2] = '/' -> Some (String.sub line i 2 ^ String.sub line (i + 3) 38)
  | _ -> None

let hash_in line = List.find_opt (fun w -> String.length w = 40 || String.length w = 64) (words line)

let says line words =
  let n = String.length words and m = String.length line in
  let rec at i = i + n <= m && (String.sub line i n = words || at (i + 1)) in
  at 0

(* "broken link from <tree>" names the sound parent, and the line after it, "to <blob>", the object that is bad. *)
let named line =
  if says line "broken link from" then None
  else match in_path line with Some o -> Some o | None -> hash_in line

let findings said =
  let add acc line =
    match named line with
    | Some o when not (List.exists (fun f -> f.object_ = o) acc) -> { object_ = o; said = String.trim line } :: acc
    | _ -> acc
  in
  List.rev (List.fold_left add [] (String.split_on_char '\n' said))

let last_line s = match List.rev (String.split_on_char '\n' (String.trim s)) with l :: _ when l <> "" -> l | _ -> "no output"

(* git fsck ends badly exactly when it has something to say, so what a failed fsck printed is read on purpose here:
   its findings are the answer, and an fsck that failed with no finding in it checked nothing. *)
let judge found (fsck : (Proc.output, Proc.failure) result) =
  match fsck with
  | Ok _ -> Sound (List.map fst found)
  | Error (f : Proc.failure) -> (
      let said = f.printed.Proc.err ^ "\n" ^ f.printed.Proc.out in
      match findings said with [] -> Unchecked ("git fsck: " ^ last_line said) | bad -> Corrupt bad)

let check dir =
  match Git.git dir ("for-each-ref" :: "--format=%(objectname) %(refname)" :: refs) with
  | Error (f : Proc.failure) -> Unchecked ("git for-each-ref: " ^ last_line f.printed.Proc.err)
  | Ok listed -> (
      match tips listed.Proc.out with
      | [] -> No_board
      | found -> judge found (Git.git dir ([ "fsck"; "--no-progress"; "--no-dangling"; "--no-reflogs" ] @ List.map snd found)))

let short_ref r =
  let strip s p =
    let n = String.length p in
    if String.length s > n && String.sub s 0 n = p then String.sub s n (String.length s - n) else s
  in
  List.fold_left strip r [ "refs/heads/"; "refs/remotes/" ]

let summary = function
  | Sound found -> "Every object reachable from " ^ String.concat ", " (List.map short_ref found) ^ " is whole"
  | No_board -> "No board and no signal here, so no object was checked"
  | Unchecked why -> "The board's objects could not be checked: " ^ why
  | Corrupt bad ->
      Printf.sprintf "%d bad object%s in the board's store: %s" (List.length bad)
        (if List.length bad = 1 then "" else "s")
        (String.concat "; " (List.map (fun f -> f.object_ ^ " (" ^ f.said ^ ")") bad))
