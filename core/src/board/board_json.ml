(* Python's json.dumps with sort_keys, by hand: Yojson writes floats, non-ASCII and spacing its own way, and a card
   blob that differs by one byte would make every compare-and-swap against a card Python wrote fail. *)

let hex4 b n = Buffer.add_string b (Printf.sprintf "\\u%04x" n)

let escape_code b n =
  if n < 0x10000 then hex4 b n
  else
    let m = n - 0x10000 in
    hex4 b (0xd800 lor (m lsr 10));
    hex4 b (0xdc00 lor (m land 0x3ff))

let escape_ascii b c =
  match c with
  | '"' -> Buffer.add_string b "\\\""
  | '\\' -> Buffer.add_string b "\\\\"
  | '\n' -> Buffer.add_string b "\\n"
  | '\r' -> Buffer.add_string b "\\r"
  | '\t' -> Buffer.add_string b "\\t"
  | '\b' -> Buffer.add_string b "\\b"
  | '\012' -> Buffer.add_string b "\\f"
  | c when c < ' ' || c = '\127' -> hex4 b (Char.code c)
  | c -> Buffer.add_char b c

let string b s =
  Buffer.add_char b '"';
  let rec go i =
    if i < String.length s then begin
      let d = String.get_utf_8_uchar s i in
      let n = Uchar.to_int (Uchar.utf_decode_uchar d) in
      if n < 0x80 then escape_ascii b s.[i] else escape_code b n;
      go (i + Uchar.utf_decode_length d)
    end
  in
  go 0;
  Buffer.add_char b '"'

(* Python's repr: the shortest digits that read back as the same float, written out in full from 1e-4 up to 1e16
   and with ".0" on a whole number, in exponent form outside that. *)
let shortest_digits f =
  let rec go p =
    let s = Printf.sprintf "%.*e" (p - 1) f in
    if p >= 17 || float_of_string s = f then s else go (p + 1)
  in
  let s = go 1 in
  let at = String.index s 'e' in
  let mantissa = String.sub s 0 at in
  (String.concat "" (String.split_on_char '.' mantissa), int_of_string (String.sub s (at + 1) (String.length s - at - 1)))

let positional digits exp =
  let n = String.length digits in
  if exp < 0 then "0." ^ String.make (-exp - 1) '0' ^ digits
  else if n <= exp + 1 then digits ^ String.make (exp + 1 - n) '0' ^ ".0"
  else String.sub digits 0 (exp + 1) ^ "." ^ String.sub digits (exp + 1) (n - exp - 1)

let exponent digits exp =
  let n = String.length digits in
  let mantissa = if n = 1 then digits else String.sub digits 0 1 ^ "." ^ String.sub digits 1 (n - 1) in
  mantissa ^ Printf.sprintf "e%+03d" exp

let float f =
  if not (Float.is_finite f) then Printf.sprintf "%g" f
  else
    let sign = if Float.sign_bit f then "-" else "" in
    let digits, exp = shortest_digits (Float.abs f) in
    sign ^ if exp >= -4 && exp < 16 then positional digits exp else exponent digits exp

let scalar (v : Jx.t) =
  match v with
  | `Null -> "null"
  | `Bool x -> string_of_bool x
  | `Int i -> string_of_int i
  | `Intlit s -> s
  | `Float f -> float f
  | _ -> ""

(* [indent] is none for one line, else the depth and the step. *)
let rec value ?(sort = true) b (indent : (int * int) option) (v : Jx.t) =
  match v with
  | `String s -> string b s
  | `Assoc kv -> items ~sort b indent '{' '}' (List.map (fun (k, x) -> (Some k, x)) (if sort then sorted kv else kv))
  | `List l -> items ~sort b indent '[' ']' (List.map (fun x -> (None, x)) l)
  | v -> Buffer.add_string b (scalar v)

and sorted kv = List.stable_sort (fun (a, _) (c, _) -> compare a c) kv

and items ~sort b indent opening closing xs =
  Buffer.add_char b opening;
  let inner = Option.map (fun (d, n) -> (d + n, n)) indent in
  let break at = Option.iter (fun (d, _) -> Buffer.add_char b '\n'; Buffer.add_string b (String.make d ' ')) at in
  List.iteri
    (fun i (k, x) ->
      if i > 0 then Buffer.add_string b (if indent = None then ", " else ",");
      break inner;
      Option.iter (fun k -> string b k; Buffer.add_string b ": ") k;
      value ~sort b inner x)
    xs;
  if xs <> [] then break indent;
  Buffer.add_char b closing

let dump ?sort indent v =
  let b = Buffer.create 256 in
  value ?sort b indent v;
  Buffer.contents b

let line v = dump None v
let pretty v = dump (Some (0, 1)) v
let in_order n v = dump ~sort:false (Some (0, n)) v
