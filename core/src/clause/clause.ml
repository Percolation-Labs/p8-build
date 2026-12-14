type t = { id : string; text : string; commit : string }
type line = Introduces of string * string | Retires of string
type state = { live : t list; dead : t list }

let after ~prefix s =
  let n = String.length prefix in
  if String.length s >= n && String.sub s 0 n = prefix then Some (String.sub s n (String.length s - n)) else None

(* The first ": " splits id from text, as the Python stand-in does. *)
let split_id rest =
  let n = String.length rest in
  let rec find i = if i + 1 >= n then None else if rest.[i] = ':' && rest.[i + 1] = ' ' then Some i else find (i + 1) in
  match find 0 with
  | Some i -> (String.sub rest 0 i, String.trim (String.sub rest (i + 2) (n - i - 2)))
  | None -> (String.trim rest, "")

let parse_line raw =
  let l = if raw <> "" && raw.[String.length raw - 1] = '\r' then String.sub raw 0 (String.length raw - 1) else raw in
  match after ~prefix:"Clause: " l with
  | Some rest ->
      let id, text = split_id rest in
      if id = "" then None else Some (Introduces (id, text))
  | None -> (
      match after ~prefix:"Supersedes: " l with
      | Some id when String.trim id <> "" -> Some (Retires (String.trim id))
      | _ -> None)

let prefix id = match String.rindex_opt id '-' with Some i -> String.sub id 0 i | None -> id

let number id =
  match String.rindex_opt id '-' with
  | Some i -> int_of_string_opt (String.sub id (i + 1) (String.length id - i - 1))
  | None -> None

let compare_id a b =
  match compare (prefix a) (prefix b) with
  | 0 -> ( match (number a, number b) with Some x, Some y when x <> y -> compare x y | _ -> compare a b)
  | c -> c

(* An id is a word of capitals and digits, a dash and a number, with no letter, digit or underscore against either end. *)
let named_in text =
  let word c = match c with 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '-' -> c | _ -> ' ' in
  let digits s = s <> "" && String.for_all (fun c -> c >= '0' && c <= '9') s in
  let capitals s = s <> "" && s.[0] >= 'A' && s.[0] <= 'Z' && String.for_all (fun c -> (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) s in
  let rec ids = function
    | a :: (b :: _ as rest) -> if capitals a && digits b then (a ^ "-" ^ b) :: ids rest else ids rest
    | _ -> []
  in
  List.concat_map (fun w -> ids (String.split_on_char '-' w)) (String.split_on_char ' ' (String.map word text))

let is_story c = match prefix c.id with "STORY" | "ACC" -> true | _ -> false

let short sha = if String.length sha > 8 then String.sub sha 0 8 else sha

let of_commits commits =
  let live = Hashtbl.create 64 and dead = Hashtbl.create 16 in
  let apply sha = function
    | Introduces (id, text) -> Hashtbl.replace live id { id; text; commit = short sha }
    | Retires id -> (
        match Hashtbl.find_opt live id with
        | Some c ->
            Hashtbl.remove live id;
            Hashtbl.replace dead id c
        | None -> ())
  in
  List.iter
    (fun (sha, message) -> List.iter (fun l -> Option.iter (apply sha) (parse_line l)) (String.split_on_char '\n' message))
    commits;
  let sorted h = List.sort (fun a b -> compare_id a.id b.id) (Hashtbl.fold (fun _ c acc -> c :: acc) h []) in
  { live = sorted live; dead = sorted dead }
