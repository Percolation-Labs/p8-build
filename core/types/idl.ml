type base = String | Int | Float | Bool | Named of string
type ty = { base : base; listed : bool }
type presence = Required | Optional | Nullable
type field = { name : string; ty : ty; presence : presence; doc : string list }
type record_ = { rname : string; rdoc : string list; fields : field list }
type case = { cname : string; cfields : field list }

type def =
  | Enum of { ename : string; edoc : string list; values : string list }
  | Record of record_
  | Tagged of { tname : string; tdoc : string list; tag : string; common : field list; cases : case list }

let ( let* ) = Result.bind

let def_name = function Enum e -> e.ename | Record r -> r.rname | Tagged t -> t.tname

(* One line of the file once its indent is measured: a comment, a blank or words. *)
type line = { no : int; indent : int; words : string list; comment : string option }

let leading s =
  let rec go i = if i < String.length s && s.[i] = ' ' then go (i + 1) else i in
  go 0

let line_of no text =
  let body = String.trim text in
  let indent = leading text in
  if String.length body > 0 && body.[0] = '#' then
    { no; indent; words = []; comment = Some (String.trim (String.sub body 1 (String.length body - 1))) }
  else { no; indent; words = String.split_on_char ' ' body |> List.filter (( <> ) ""); comment = None }

let base_of known = function
  | "string" -> Ok String
  | "int" -> Ok Int
  | "float" -> Ok Float
  | "bool" -> Ok Bool
  | n when List.mem n known -> Ok (Named n)
  | n -> Error (Printf.sprintf "the type %S is not defined above" n)

let presence_of = function
  | [] -> Ok Required
  | [ "optional" ] -> Ok Optional
  | [ "nullable" ] -> Ok Nullable
  | w -> Error ("after a type only optional or nullable may follow, not " ^ String.concat " " w)

let field_of known doc l =
  match l.words with
  | name :: ":" :: "list" :: b :: rest ->
      let* base = base_of known b in
      let* presence = presence_of rest in
      Ok { name; ty = { base; listed = true }; presence; doc }
  | name :: ":" :: b :: rest ->
      let* base = base_of known b in
      let* presence = presence_of rest in
      Ok { name; ty = { base; listed = false }; presence; doc }
  | _ -> Error "a field is written `name : type`"

let at l r = Result.map_error (fun e -> Printf.sprintf "line %d: %s" l.no e) r

(* The lines indented under a header, with the comments kept as docs of the line after them. *)
let rec block indent acc doc = function
  | l :: rest when l.comment <> None && l.indent >= indent -> block indent acc (doc @ Option.to_list l.comment) rest
  | l :: rest when l.words <> [] && l.indent >= indent -> block indent ((doc, l) :: acc) [] rest
  | l :: rest when l.words = [] && l.comment = None -> block indent acc doc rest
  | rest -> (List.rev acc, rest)

let fields_of known lines =
  List.fold_left
    (fun acc (doc, l) ->
      let* fs = acc in
      let* f = at l (field_of known doc l) in
      Ok (fs @ [ f ]))
    (Ok []) lines

let enum_of name doc lines =
  let bad = List.find_opt (fun (_, l) -> List.length l.words <> 1) lines in
  match bad with
  | Some (_, l) -> at l (Error "an enum lists one value a line")
  | None -> Ok (Enum { ename = name; edoc = doc; values = List.map (fun (_, l) -> List.hd l.words) lines })

let is_case (_, l) = match l.words with "case" :: _ -> true | _ -> false

(* The lines of a tagged type after its common fields: [case name], each with its fields indented under it. *)
let rec cases_of known acc = function
  | [] -> Ok (List.rev acc)
  | ((_, l) as x) :: rest when is_case x -> (
      let mine = List.to_seq rest |> Seq.take_while (fun (_, f) -> f.indent > l.indent) |> List.of_seq in
      let after = List.filteri (fun i _ -> i >= List.length mine) rest in
      let* cfields = fields_of known mine in
      match l.words with
      | [ _; cname ] -> cases_of known ({ cname; cfields } :: acc) after
      | _ -> at l (Error "a case is written `case name`"))
  | (_, l) :: _ -> at l (Error "after the common fields of a tagged type only `case name` lines follow")

let tagged_of known name doc tag lines =
  let common = List.to_seq lines |> Seq.take_while (fun x -> not (is_case x)) |> List.of_seq in
  let* common_fields = fields_of known common in
  let* cases = cases_of known [] (List.filteri (fun i _ -> i >= List.length common) lines) in
  Ok (Tagged { tname = name; tdoc = doc; tag; common = common_fields; cases })

let def_of known doc (l : line) lines =
  match l.words with
  | [ "enum"; name ] -> enum_of name doc lines
  | [ "record"; name ] ->
      let* fields = fields_of known lines in
      Ok (Record { rname = name; rdoc = doc; fields })
  | [ "tagged"; name; "by"; tag ] -> tagged_of known name doc tag lines
  | _ -> at l (Error "a definition starts `enum Name`, `record Name` or `tagged Name by field`")

let rec defs known acc doc = function
  | [] -> Ok (List.rev acc)
  | l :: rest when l.comment <> None -> defs known acc (doc @ Option.to_list l.comment) rest
  | l :: rest when l.words = [] -> defs known acc [] rest
  | l :: rest ->
      let lines, after = block (l.indent + 1) [] [] rest in
      let* d = def_of known doc l lines in
      defs (def_name d :: known) (d :: acc) [] after

let parse text = defs [] [] [] (List.mapi (fun i t -> line_of (i + 1) t) (String.split_on_char '\n' text))
