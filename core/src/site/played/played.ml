type edge = { from_ : string; to_ : string; does : string option; carries : string option }
type thing = { id : string; owner : string; about : string }

let ( let* ) = Result.bind

let required j key what =
  Option.to_result ~none:(Printf.sprintf "the schematic has %s with no %s: %s" what key (Jx.to_line j)) (Jx.str_opt j key)

let edge_of j =
  let* from_ = required j "from" "an edge" in
  let* to_ = required j "to" "an edge" in
  Ok { from_; to_; does = Jx.str_opt j "does"; carries = Jx.str_opt j "carries" }

let thing_of j =
  let* id = required j "id" "a thing" in
  let* owner = required j "owner" "a thing" in
  Ok { id; owner; about = Jx.str ~default:"" j "about" }

let all f l =
  List.fold_right (fun j acc -> let* rest = acc in let* x = f j in Ok (x :: rest)) l (Ok [])

let of_schematic raw =
  let* edges = all edge_of (Jx.list raw "edges") in
  let* things = all thing_of (Jx.list raw "things") in
  Ok (edges, things)

(* A thing is named by what it is, a space, and its name. *)
let type_named ~things e =
  let as_type id = match String.index_opt id ' ' with
    | Some i when String.sub id 0 i = "type" -> Some (String.sub id (i + 1) (String.length id - i - 1))
    | Some _ | None -> None
  in
  match e.carries with
  | Some t -> Some t
  | None -> if List.exists (fun t -> t.id = e.to_) things then as_type e.to_ else None

let opt_str = function Some s -> `String s | None -> `Null

let json (edges, things) =
  let thing_json id =
    match List.find_opt (fun t -> t.id = id) things with
    | Some t -> `Assoc [ ("id", `String t.id); ("owner", `String t.owner); ("about", `String t.about) ]
    | None -> `Null
  in
  let type_json = function
    | Some name -> `Assoc [ ("name", `String name); ("definition", `Null); ("samples", `List []) ]
    | None -> `Null
  in
  let edge e =
    `Assoc
      [ ("from", `String e.from_); ("to", `String e.to_); ("does", opt_str e.does); ("carries", opt_str e.carries);
        ("thing", thing_json e.to_); ("type", type_json (type_named ~things e)) ]
  in
  `List (List.map edge edges)
