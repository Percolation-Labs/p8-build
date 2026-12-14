type t = { key : string; default : Jx.t; choices : Jx.t; means : string; enforced : string }

let of_json j =
  { key = Jx.str j "key"; default = Jx.field j "default"; choices = Jx.field j "choices"; means = Jx.str j "means"; enforced = Jx.str j "enforced" }

let all = match Jx.parse Settings_table.text with Ok (`List l) -> List.map of_json l | Ok _ | Error _ -> []

(* A value that is not one of a list is a whole number, a list of shell commands, or a list of kinds of file, which the
   words of the table name after the colon. *)
let each allowed = function `List l -> List.for_all (function `String s -> allowed s | _ -> false) l | _ -> false

let allowed value = function
  | `List choices -> List.mem value choices
  | `String "a whole number" -> ( match value with `Int n -> n > 0 | _ -> false)
  | `String words when String.contains words ':' ->
      let kinds = List.nth (String.split_on_char ':' words) 1 in
      each (fun k -> List.mem k (List.map String.trim (String.split_on_char ',' kinds))) value
  | _ -> each (fun command -> String.trim command <> "") value

(* How many agents this machine can serve at once: the processors this process may run on, as the system counts them. *)
let processors () =
  let counted prog args = match Proc.run prog args with Ok said -> int_of_string_opt (String.trim said.out) | Error _ -> None in
  match counted "nproc" [] with Some n -> n | None -> Option.value ~default:1 (counted "getconf" [ "_NPROCESSORS_ONLN" ])

let value (c : Schematic.config) s =
  let of_section = match String.split_on_char '.' s.key with [ section; name ] -> Jx.field (Jx.field c.raw_config section) name | _ -> `Null in
  let value = match (of_section, s.default) with `Null, `Null -> `Int (processors ()) | `Null, default -> default | given, _ -> given in
  if allowed value s.choices then Ok value
  else
    let choices = match s.choices with `List l -> String.concat " or " (List.map Jx.to_line l) | `String words -> words | _ -> "" in
    Error (Printf.sprintf "setting %s is %s. It must be %s." s.key (Jx.to_line value) choices)
