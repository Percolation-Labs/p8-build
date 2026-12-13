open Idl

let sprintf = Printf.sprintf
(* Every keyword of OCaml 4.14, so a field of any name is a valid label. *)
let keywords =
  [ "and"; "as"; "assert"; "begin"; "class"; "constraint"; "do"; "done"; "downto"; "else"; "end"; "exception"; "external";
    "false"; "for"; "fun"; "function"; "functor"; "if"; "in"; "include"; "inherit"; "initializer"; "lazy"; "let"; "match";
    "method"; "module"; "mutable"; "new"; "nonrec"; "object"; "of"; "open"; "or"; "private"; "rec"; "sig"; "struct"; "then";
    "to"; "true"; "try"; "type"; "val"; "virtual"; "when"; "while"; "with"; "land"; "lor"; "lxor"; "lsl"; "lsr"; "asr"; "mod" ]
let label n = if List.mem n keywords then n ^ "_" else n

(* Card -> card, PutRefused -> put_refused. *)
let snake n =
  String.to_seq n
  |> Seq.mapi (fun i c -> if i > 0 && Char.uppercase_ascii c = c && Char.lowercase_ascii c <> c then sprintf "_%c" c else String.make 1 c)
  |> List.of_seq |> String.concat "" |> String.lowercase_ascii

let base_type = function String -> "string" | Int -> "int" | Float -> "float" | Bool -> "bool" | Named n -> snake n
let base_conv = function
  | String -> "Types_codec.string"
  | Int -> "Types_codec.int"
  | Float -> "Types_codec.float"
  | Bool -> "Types_codec.bool"
  | Named n -> snake n ^ "_conv"

let conv_of ty = if ty.listed then sprintf "(Types_codec.list %s)" (base_conv ty.base) else base_conv ty.base

let type_of f =
  let t = base_type f.ty.base ^ if f.ty.listed then " list" else "" in
  match f.presence with Required -> t | Optional | Nullable -> t ^ " option"

let doc = function [] -> "" | d -> sprintf "  (** %s *)" (String.concat " " d)
let record_type name fields =
  let line f = sprintf "  %s : %s;%s" (label f.name) (type_of f) (doc f.doc) in
  sprintf "type %s = {\n%s\n}\n" name (String.concat "\n" (List.map line fields))

let reader = function Required -> "required" | Optional -> "optional" | Nullable -> "nullable"
let putter = function Required -> "put" | Optional -> "put_optional" | Nullable -> "put_nullable"

(* [name_read o] reads the fields after checking that the object holds no other key than [keys]. *)
let read_fn name keys fields =
  let one f = sprintf "  let* %s = Types_codec.%s o %S %s in\n" (label f.name) (reader f.presence) f.name (conv_of f.ty) in
  sprintf "let %s_read (o : Types_codec.obj) : (%s, string) result =\n  let* () = Types_codec.only o [ %s ] in\n%s  Ok ({ %s } : %s)\n"
    name name
    (String.concat "; " (List.map (sprintf "%S") keys))
    (String.concat "" (List.map one fields))
    (String.concat "; " (List.map (fun f -> label f.name) fields))
    name

let fields_fn name fields =
  let one f = sprintf "Types_codec.%s %S %s x.%s" (putter f.presence) f.name (conv_of f.ty) (label f.name) in
  sprintf "let %s_fields (x : %s) = List.concat [ %s ]\n" name name (String.concat "; " (List.map one fields))

let conv_values name what =
  sprintf "let %s_conv = Types_codec.conv ~what:%S %s_read %s_fields\nlet %s_of_json = %s_conv.Types_codec.read\nlet %s_to_json = %s_conv.Types_codec.write\n"
    name what name name name name name name

let record_ml name what keys fields = record_type name fields ^ read_fn name keys fields ^ fields_fn name fields ^ conv_values name what
let names fields = List.map (fun f -> f.name) fields

let enum_ml name values =
  let ctor v = String.capitalize_ascii v in
  sprintf "type %s = %s\n\nlet %s_conv : %s Types_codec.conv =\n  { read = (function %s | j -> Error (\"expected one of %s, got \" ^ Yojson.Safe.to_string j)); write = (function %s) }\nlet %s_of_json = %s_conv.Types_codec.read\nlet %s_to_json = %s_conv.Types_codec.write\n"
    name (String.concat " | " (List.map ctor values)) name name
    (String.concat " | " (List.map (fun v -> sprintf "`String %S -> Ok %s" v (ctor v)) values))
    (String.concat ", " values)
    (String.concat " | " (List.map (fun v -> sprintf "%s -> `String %S" (ctor v) v) values))
    name name name name

let case_ml tname tag common (c : case) =
  let name = sprintf "%s_%s" tname c.cname in
  let keys = (tag :: names common) @ names c.cfields in
  record_type name c.cfields ^ read_fn name keys c.cfields ^ fields_fn name c.cfields

let body_ml tname tag cases =
  let body = tname ^ "_body" and ctor c = String.capitalize_ascii c.cname in
  let read c = sprintf "  | %S -> Result.map (fun x -> %s x) (%s_%s_read o)\n" c.cname (ctor c) tname c.cname in
  let write c = sprintf "  | %s x -> (%S, `String %S) :: %s_%s_fields x\n" (ctor c) tag c.cname tname c.cname in
  sprintf "type %s = %s\n\nlet %s_read (o : Types_codec.obj) : (%s, string) result =\n  let* tag = Types_codec.required o %S Types_codec.string in\n  match tag with\n%s  | other -> Error (\"no case \" ^ other)\n\nlet %s_fields = function\n%s\nlet %s_kinds = [ %s ]\n"
    body (String.concat " | " (List.map (fun c -> sprintf "%s of %s_%s" (ctor c) tname c.cname) cases))
    body body tag (String.concat "" (List.map read cases)) body (String.concat "" (List.map write cases))
    tname (String.concat "; " (List.map (fun c -> sprintf "%S" c.cname) cases))

let tagged_ml tname what tag common cases =
  let all = common @ [ { name = "body"; ty = { base = Named (tname ^ "_body"); listed = false }; presence = Required; doc = [ "the case its tag names" ] } ] in
  let one f = sprintf "  let* %s = Types_codec.required o %S %s in\n" (label f.name) f.name (conv_of f.ty) in
  String.concat "\n" (List.map (case_ml tname tag common) cases)
  ^ "\n" ^ body_ml tname tag cases ^ "\n" ^ record_type tname all
  ^ sprintf "let %s_read (o : Types_codec.obj) : (%s, string) result =\n%s  let* body = %s_body_read o in\n  Ok ({ %s; body } : %s)\n"
      tname tname (String.concat "" (List.map one common)) tname (String.concat "; " (List.map (fun f -> label f.name) common)) tname
  ^ sprintf "let %s_fields (x : %s) = List.concat [ %s; %s_body_fields x.body ]\n" tname tname
      (String.concat "; " (List.map (fun f -> sprintf "Types_codec.put %S %s x.%s" f.name (conv_of f.ty) (label f.name)) common)) tname
  ^ conv_values tname what

let def_ml = function
  | Enum e -> enum_ml (snake e.ename) e.values
  | Record r -> record_ml (snake r.rname) r.rname (names r.fields) r.fields
  | Tagged t -> tagged_ml (snake t.tname) t.tname t.tag t.common t.cases

let header = "(* Generated by core/types/p8types from a .types file. Do not edit: change the definition. *)\n\n"
let ml defs = header ^ "let ( let* ) = Result.bind\n\n" ^ String.concat "\n" (List.map def_ml defs)

let values name what =
  sprintf "val %s_conv : %s Types_codec.conv\n(** Pure. How a %s is read from JSON and written to it. *)\n\nval %s_of_json : Yojson.Safe.t -> (%s, string) result\n(** Pure. A %s, or what was missing, mistyped or not part of the type. *)\n\nval %s_to_json : %s -> Yojson.Safe.t\n(** Pure. The %s as JSON. *)\n"
    name name what name name what name name what

let documented d text = (match d with [] -> text | d -> text ^ sprintf "(** %s *)\n" (String.concat " " d)) ^ "\n"

let def_mli = function
  | Enum e -> documented e.edoc (sprintf "type %s = %s\n" (snake e.ename) (String.concat " | " (List.map String.capitalize_ascii e.values))) ^ "\n" ^ values (snake e.ename) e.ename
  | Record r -> documented r.rdoc (record_type (snake r.rname) r.fields) ^ "\n" ^ values (snake r.rname) r.rname
  | Tagged t ->
      let n = snake t.tname in
      String.concat "" (List.map (fun c -> documented [ sprintf "The fields of the %s case %s." t.tname c.cname ] (record_type (sprintf "%s_%s" n c.cname) c.cfields)) t.cases)
      ^ documented [ sprintf "Which %s it is, by its %s." t.tname t.tag ]
          (sprintf "type %s_body = %s\n" n (String.concat " | " (List.map (fun c -> sprintf "%s of %s_%s" (String.capitalize_ascii c.cname) n c.cname) t.cases)))
      ^ documented t.tdoc (record_type n (t.common @ [ { name = "body"; ty = { base = Named (t.tname ^ "_body"); listed = false }; presence = Required; doc = [ "the case its " ^ t.tag ^ " names" ] } ]))
      ^ "\n" ^ values n t.tname
      ^ sprintf "\nval %s_kinds : string list\n(** Pure. Every %s this %s has a case for, so a reader tells a %s it does not know from a %s it reads wrong. *)\n"
          n t.tag t.tname t.tag t.tname

let mli defs = header ^ String.concat "\n" (List.map def_mli defs)
