let ( let* ) = Result.bind

type kind = Blob | Tree | Commit | Tag

let kind_of_string (word : string) : (kind, string) result =
  match word with
  | "blob" -> Ok Blob
  | "tree" -> Ok Tree
  | "commit" -> Ok Commit
  | "tag" -> Ok Tag
  | other -> Error ("an object of the kind " ^ other ^ ", which Git does not keep")

let kind_to_string (kind : kind) : string = match kind with Blob -> "blob" | Tree -> "tree" | Commit -> "commit" | Tag -> "tag"

(* SHA-1 over 32-bit words held in native ints, each result cut back to 32 bits. *)
let mask = 0xFFFF_FFFF
let rol (x : int) (n : int) : int = ((x lsl n) lor (x lsr (32 - n))) land mask

(* The message, a 1 bit, zeros, and its length in bits as eight bytes, to a whole number of 64-byte blocks. *)
let padded (s : string) : Bytes.t =
  let len = String.length s in
  let size = ((len + 8) / 64 + 1) * 64 in
  let b = Bytes.make size '\000' in
  Bytes.blit_string s 0 b 0 len;
  Bytes.set b len '\x80';
  for i = 0 to 7 do Bytes.set b (size - 1 - i) (Char.chr (((len * 8) lsr (8 * i)) land 0xff)) done;
  b

let schedule (b : Bytes.t) (at : int) : int array =
  let w = Array.make 80 0 in
  for t = 0 to 15 do w.(t) <- Int32.to_int (Bytes.get_int32_be b (at + (4 * t))) land mask done;
  for t = 16 to 79 do w.(t) <- rol (w.(t - 3) lxor w.(t - 8) lxor w.(t - 14) lxor w.(t - 16)) 1 done;
  w

let round (t : int) (b : int) (c : int) (d : int) : int * int =
  if t < 20 then ((b land c) lor (lnot b land d) land mask, 0x5A827999)
  else if t < 40 then (b lxor c lxor d, 0x6ED9EBA1)
  else if t < 60 then ((b land c) lor (b land d) lor (c land d), 0x8F1BBCDC)
  else (b lxor c lxor d, 0xCA62C1D6)

let block (h : int array) (w : int array) : unit =
  let a = ref h.(0) and b = ref h.(1) and c = ref h.(2) and d = ref h.(3) and e = ref h.(4) in
  for t = 0 to 79 do
    let f, k = round t !b !c !d in
    let next = (rol !a 5 + f + !e + k + w.(t)) land mask in
    e := !d; d := !c; c := rol !b 30; b := !a; a := next
  done;
  List.iteri (fun i v -> h.(i) <- (h.(i) + v) land mask) [ !a; !b; !c; !d; !e ]

let sha1 (s : string) : string =
  let b = padded s in
  let h = [| 0x67452301; 0xEFCDAB89; 0x98BADCFE; 0x10325476; 0xC3D2E1F0 |] in
  for n = 0 to (Bytes.length b / 64) - 1 do block h (schedule b (64 * n)) done;
  String.concat "" (Array.to_list (Array.map (Printf.sprintf "%08x") h))

let framed (kind : kind) (content : string) : string = Printf.sprintf "%s %d\000%s" (kind_to_string kind) (String.length content) content
let name (kind : kind) (content : string) : string = sha1 (framed kind content)

let adler32 (s : string) : int =
  let a = ref 1 and b = ref 0 in
  String.iter (fun ch -> a := (!a + Char.code ch) mod 65521; b := (!b + !a) mod 65521) s;
  (!b lsl 16) lor !a

(* zlib: a header, deflate blocks stored as they are (at most 65535 bytes each, the last one marked), then Adler-32. *)
let deflated (s : string) : string =
  let n = String.length s in
  let out = Buffer.create (n + 16 + (5 * (n / 65535))) in
  Buffer.add_string out "\x78\x01";
  let rec blocks at =
    let len = min 65535 (n - at) in
    let last = at + len >= n in
    Buffer.add_char out (if last then '\001' else '\000');
    Buffer.add_uint16_le out len;
    Buffer.add_uint16_le out (len lxor 0xFFFF);
    Buffer.add_substring out s at len;
    if not last then blocks (at + len)
  in
  blocks 0;
  Buffer.add_int32_be out (Int32.of_int (adler32 s));
  Buffer.contents out

let loose (kind : kind) (content : string) : string = deflated (framed kind content)

let hex_to_raw (hex : string) : string = String.init 20 (fun i -> Char.chr (int_of_string ("0x" ^ String.sub hex (2 * i) 2)))
let raw_to_hex (raw : string) : string = String.concat "" (List.init 20 (fun i -> Printf.sprintf "%02x" (Char.code raw.[i])))

(* Git writes a folder's mode without its leading zero, and sorts a folder as if its name ended in a slash. *)
let raw_mode (kind : Board_tree.kind) : string = match kind with Board_tree.Tree -> "40000" | Board_tree.Blob _ -> Board_tree.mode_to kind
let sort_key (e : Board_tree.entry) : string = match e.kind with Board_tree.Tree -> e.name ^ "/" | Board_tree.Blob _ -> e.name

let tree_bytes (entries : Board_tree.entry list) : string =
  let sorted = List.sort (fun a b -> compare (sort_key a) (sort_key b)) entries in
  String.concat "" (List.map (fun (e : Board_tree.entry) -> raw_mode e.kind ^ " " ^ e.name ^ "\000" ^ hex_to_raw e.hash) sorted)

(* One entry at [at]: "<mode> <name>\000" and twenty bytes of hash; the entry and where the next one starts. *)
let entry_at (raw : string) (at : int) : (Board_tree.entry * int, string) result =
  match (String.index_from_opt raw at ' ', String.index_from_opt raw at '\000') with
  | Some sp, Some nul when sp < nul && nul + 21 <= String.length raw ->
      let mode = String.sub raw at (sp - at) in
      let* kind = Board_tree.mode_of (if mode = "40000" then "040000" else mode) in
      Ok ({ Board_tree.name = String.sub raw (sp + 1) (nul - sp - 1); kind; hash = raw_to_hex (String.sub raw (nul + 1) 20) }, nul + 21)
  | _ -> Error (Printf.sprintf "a tree object that breaks off at byte %d" at)

let tree_entries (raw : string) : (Board_tree.entry list, string) result =
  let rec go at acc =
    if at >= String.length raw then Ok (List.rev acc)
    else
      let* e, next = entry_at raw at in
      go next (e :: acc)
  in
  go 0 []
