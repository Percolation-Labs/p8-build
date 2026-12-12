type t = Yojson.Safe.t

let parse s =
  try Ok (Yojson.Safe.from_string s) with
  | Yojson.Json_error m -> Error m
  | Yojson.End_of_input -> Error "empty input"

let field j k = match j with `Assoc kv -> (try List.assoc k kv with Not_found -> `Null) | _ -> `Null
let str_opt j k = match field j k with `String s -> Some s | _ -> None
let str ?(default = "") j k = Option.value (str_opt j k) ~default
let int_opt j k = match field j k with `Int i -> Some i | _ -> None

let float_opt j k =
  match field j k with `Float f -> Some f | `Int i -> Some (float_of_int i) | _ -> None

let bool ?(default = false) j k = match field j k with `Bool b -> b | _ -> default
let list j k = match field j k with `List l -> l | _ -> []
let strings j k = List.filter_map (function `String s -> Some s | _ -> None) (list j k)
let to_line j = Yojson.Safe.to_string j
