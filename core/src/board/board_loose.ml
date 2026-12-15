type kind = Blob | Tree | Commit | Tag

let kind_of_string (word : string) : (kind, string) result =
  match word with
  | "blob" -> Ok Blob
  | "tree" -> Ok Tree
  | "commit" -> Ok Commit
  | "tag" -> Ok Tag
  | other -> Error ("an object of the kind " ^ other ^ ", which Git does not keep")

let kind_to_string (kind : kind) : string = match kind with Blob -> "blob" | Tree -> "tree" | Commit -> "commit" | Tag -> "tag"

(* Legacy need identifiers depend on this digest; Git itself now handles all object storage.
   SHA-1 over 32-bit words held in native ints, each result cut back to 32 bits. *)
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
