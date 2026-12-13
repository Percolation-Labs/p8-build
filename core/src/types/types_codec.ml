type json = Yojson.Safe.t
type 'a conv = { read : json -> ('a, string) result; write : 'a -> json }
module Fields = Map.Make (String)

type obj = { what : string; kv : json Fields.t }

let ( let* ) = Result.bind
let shown j = Yojson.Safe.to_string j
let expected word j = Error (Printf.sprintf "expected %s, got %s" word (shown j))
let string = { read = (function `String s -> Ok s | j -> expected "a string" j); write = (fun s -> `String s) }
let int = { read = (function `Int i -> Ok i | j -> expected "an int" j); write = (fun i -> `Int i) }

let float =
  { read = (function `Float f -> Ok f | `Int i -> Ok (float_of_int i) | j -> expected "a number" j); write = (fun f -> `Float f) }

let bool = { read = (function `Bool b -> Ok b | j -> expected "true or false" j); write = (fun b -> `Bool b) }

let list c =
  let rec all acc = function
    | [] -> Ok (List.rev acc)
    | j :: rest ->
        let* x = c.read j in
        all (x :: acc) rest
  in
  { read = (function `List l -> all [] l | j -> expected "a list" j); write = (fun xs -> `List (List.map c.write xs)) }

let conv ~what read fields =
  let read = function
    | `Assoc kv -> read { what; kv = Fields.of_seq (List.to_seq kv) }
    | j -> Error (Printf.sprintf "%s: expected an object, got %s" what (shown j))
  in
  { read; write = (fun x -> `Assoc (fields x)) }

let only o keys =
  match Fields.min_binding_opt (Fields.filter (fun k _ -> not (List.mem k keys)) o.kv) with
  | Some (k, _) -> Error (Printf.sprintf "%s: the field %s is not part of the type" o.what k)
  | None -> Ok ()

let named o k c j = Result.map_error (fun e -> Printf.sprintf "%s: field %s: %s" o.what k e) (c.read j)

let required o k c =
  match Fields.find_opt k o.kv with
  | None | Some `Null -> Error (Printf.sprintf "%s: the field %s is missing" o.what k)
  | Some j -> named o k c j

let optional o k c = match Fields.find_opt k o.kv with None -> Ok None | Some j -> Result.map Option.some (named o k c j)

let nullable o k c =
  match Fields.find_opt k o.kv with
  | None -> Error (Printf.sprintf "%s: the field %s is missing; it is null when there is none" o.what k)
  | Some `Null -> Ok None
  | Some j -> Result.map Option.some (named o k c j)

let put k c x = [ (k, c.write x) ]
let put_optional k c = function None -> [] | Some x -> [ (k, c.write x) ]
let put_nullable k c = function None -> [ (k, `Null) ] | Some x -> [ (k, c.write x) ]
