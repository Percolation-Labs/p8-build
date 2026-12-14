type literal = { line : int; text : string }
type func = { first : int; name : string; lines : int; branches : int }
type t = { blanked : string; literals : literal list; env : string list }

let at src i sub = i + String.length sub <= String.length src && String.sub src i (String.length sub) = sub
let is_ident c = match c with 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | '\'' -> true | _ -> false
let is_space c = c = ' ' || c = '\n' || c = '\t' || c = '\r' || c = '\012'

(* Where a run of characters that hold [ok] ends. *)
let rec run ok src i = if i < String.length src && ok src.[i] then run ok src (i + 1) else i

(* ---- comments and literals ---- *)

(* Past the closing quote of the string that opens at [i]. *)
let string_end src i =
  let n = String.length src in
  let rec go j = if j >= n then n else if src.[j] = '\\' then go (j + 2) else if src.[j] = '"' then j + 1 else go (j + 1) in
  go (i + 1)

(* Past the character literal that opens at [i], when one does: a quote after a name is part of the name. *)
let char_end src i =
  let closes j = at src j "'" in
  if i > 0 && is_ident src.[i - 1] then None
  else if at src (i + 1) "\\" then Option.map (fun j -> j + 1) (List.find_opt closes [ i + 3; i + 5; i + 6 ])
  else if closes (i + 2) && not (at src (i + 1) "'" || at src (i + 1) "\n") then Some (i + 3)
  else None

(* Past the comment that opens at [i]. Comments nest, and a string or a character inside one is read as such. *)
let comment_end src i =
  let n = String.length src in
  let rec go depth j =
    if j >= n then n
    else if at src j "(*" then go (depth + 1) (j + 2)
    else if at src j "*)" then if depth = 1 then j + 2 else go (depth - 1) (j + 2)
    else if src.[j] = '"' then go depth (string_end src j)
    else go depth (Option.value (if src.[j] = '\'' then char_end src j else None) ~default:(j + 1))
  in
  go 0 i

(* Past the quoted string {id|...|id} that opens at [i], when one does. *)
let quoted_end src i =
  let j = run (fun c -> c = '_' || (c >= 'a' && c <= 'z')) src (i + 1) in
  let close = "|" ^ String.sub src (i + 1) (j - i - 1) ^ "}" in
  let rec go k = if k >= String.length src then k else if at src k close then k + String.length close else go (k + 1) in
  if at src j "|" then Some (go (j + 1)) else None

let opened src i =
  match src.[i] with
  | '(' when at src i "(*" -> Some (comment_end src i)
  | '"' -> Some (string_end src i)
  | '{' -> quoted_end src i
  | '\'' -> char_end src i
  | _ -> None

(* What a string literal holds, between its quotes. *)
let inside src i stop = if src.[i] = '"' && stop - i >= 2 then Some (String.sub src (i + 1) (stop - i - 2)) else None
let newlines src a b = String.fold_left (fun k c -> if c = '\n' then k + 1 else k) 0 (String.sub src a (b - a))

let env_calls = [ "Sys.getenv"; "Sys.getenv_opt"; "Unix.putenv" ]
let env_name s = s <> "" && s.[0] >= 'A' && s.[0] <= 'Z' && String.for_all (fun c -> c = '_' || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')) s

let read src =
  let n = String.length src and out = Buffer.create (String.length src) in
  let called () =  (* what stands before a literal, to know a call by its name *)
    let before = Buffer.sub out (max 0 (Buffer.length out - 60)) (min 60 (Buffer.length out)) in
    List.exists (fun call -> String.ends_with ~suffix:call (String.trim before)) env_calls
  in
  let rec go i line literals env =
    if i >= n then { blanked = Buffer.contents out; literals = List.rev literals; env = List.rev env }
    else
      match opened src i with
      | None -> Buffer.add_char out src.[i]; go (i + 1) (line + newlines src i (i + 1)) literals env
      | Some stop ->
          let stop = min stop n in
          let text = inside src i stop in
          let env = match text with Some name when env_name name && called () -> name :: env | _ -> env in
          String.iter (fun c -> Buffer.add_char out (if c = '\n' then c else ' ')) (String.sub src i (stop - i));
          go stop (line + newlines src i stop) (List.rev_append (Option.to_list (Option.map (fun text -> { line; text }) text)) literals) env
  in
  go 0 1 [] []

(* ---- branches ---- *)

let is_op c = String.contains "!$%&*+-./:<=>?@^|~#" c

let tokens text =
  let rec go i acc =
    if i >= String.length text then List.rev acc
    else if is_space text.[i] then go (i + 1) acc
    else
      let c = text.[i] in
      let stop =
        if at text i "[|" || at text i "|]" then i + 2
        else if is_ident c && c <> '\'' then run is_ident text i
        else if is_op c then run is_op text i
        else i + 1
      in
      go stop (String.sub text i (stop - i) :: acc)
  in
  go 0 []

(* One bracket the tokens are inside: whether a match, function or try has opened arms in it, and whether the
   tokens are between the start of an arm and its arrow. *)
type level = { bracket : string; arms : bool; pattern : bool }

let opens = [ "("; "["; "{"; "[|"; "begin"; "struct"; "sig"; "object" ]
let closes = [ ")"; "]"; "}"; "|]"; "end" ]

(* The levels after one token, the innermost first, and what the token adds to the branches. *)
let step (levels, count) token =
  match levels with
  | _ when List.mem token opens -> ({ bracket = token; arms = false; pattern = false } :: levels, count)
  | _ :: (_ :: _ as outer) when List.mem token closes -> (outer, count)
  | top :: outer when List.mem token [ "with"; "function" ] && top.bracket <> "{" ->  (* { r with ... } is a record *)
      ({ top with arms = true; pattern = true } :: outer, count + 1)
  | top :: outer when token = "|" && top.arms && not top.pattern -> ({ top with pattern = true } :: outer, count + 1)
  | top :: outer when token = "->" -> ({ top with pattern = false } :: outer, count)
  | _ -> (levels, if token = "if" then count + 1 else count)

let branches text = snd (List.fold_left step ([ { bracket = ""; arms = false; pattern = false } ], 0) (tokens text))

(* ---- functions ---- *)

let top_words = [ "let"; "and"; "type"; "module"; "open"; "include"; "exception"; "external"; "class"; "val" ]

(* The top-level keyword a line starts with, [""] for an attribute or ;;, and none for a line inside an item. *)
let top line =
  let word = String.sub line 0 (run is_ident line 0) in
  if List.mem word top_words then Some word else if at line 0 "[@@@" || at line 0 ";;" then Some "" else None

(* The name a let binds: what follows let, and rec, when it is a name or stands in brackets. *)
let bound line =
  let skip i = run is_space line i in
  let after_word i = skip (run is_ident line i) in
  let start = after_word 0 in
  let start = if at line start "rec" && after_word start > start + 3 then after_word start else start in
  if start < 4 || start >= String.length line then None
  else
    match (line.[start], String.index_from_opt line start ')') with
    | '(', Some close -> Some (String.sub line start (close + 1 - start))
    | ('a' .. 'z' | '_'), _ -> Some (String.sub line start (run is_ident line start - start))
    | _ -> None

let functions t =
  let lines = Array.of_list (String.split_on_char '\n' t.blanked) in
  let starts = List.filter_map (fun i -> Option.map (fun w -> (i, w)) (top lines.(i))) (List.init (Array.length lines) Fun.id) in
  let rec last first i = if i > first && String.trim lines.(i) = "" then last first (i - 1) else i in
  let rec go chain = function
    | [] -> []
    | (i, word) :: rest -> (
        let chain = if word = "and" then chain else word in
        let stop = last i ((match rest with (next, _) :: _ -> next | [] -> Array.length lines) - 1) in
        match bound lines.(i) with
        | Some name when chain = "let" ->
            let count = stop - i + 1 in
            { first = i + 1; name; lines = count; branches = branches (String.concat "\n" (Array.to_list (Array.sub lines i count))) } :: go chain rest
        | _ -> go chain rest)
  in
  go "" starts
