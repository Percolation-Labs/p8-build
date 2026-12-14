type t = { name : string; command : string list; extensions : string list; dir : string }

let protocol = 1
let ( let* ) = Result.bind

let replace_all ~sub ~by s =
  let n = String.length sub and b = Buffer.create (String.length s) in
  let rec go i =
    if i > String.length s - n then Buffer.add_string b (String.sub s i (String.length s - i))
    else if String.sub s i n = sub then (Buffer.add_string b by; go (i + n))
    else (Buffer.add_char b s.[i]; go (i + 1))
  in
  go 0;
  Buffer.contents b

let of_manifest ~dir text =
  let* j = Result.map_error (fun m -> "pack.json is not JSON: " ^ m) (Jx.parse text) in
  match Jx.strings j "command" with
  | [] -> Error ("pack.json in " ^ dir ^ " has no command")
  | command ->
      Ok
        { name = Jx.str ~default:(Filename.basename dir) j "name";
          command = List.map (replace_all ~sub:"{pack}" ~by:dir) command; extensions = Jx.strings j "extensions"; dir }

let packs_dir () =
  let rec up dir =
    let here = Filename.concat dir "packs" in
    if Sys.file_exists here && Sys.is_directory here then Some here
    else
      let parent = Filename.dirname dir in
      if parent = dir then None else up parent
  in
  match Sys.getenv_opt "P8_PACKS" with
  | Some d when d <> "" -> Some d
  | _ ->
      let exe = Sys.executable_name in
      let exe = try Unix.realpath exe with Unix.Unix_error _ | Invalid_argument _ -> exe in
      up (Filename.dirname exe)

let installed dir =
  let entries = try List.sort compare (Array.to_list (Sys.readdir dir)) with Sys_error _ -> [] in
  List.filter_map
    (fun e ->
      let d = Filename.concat dir e in
      let manifest = Filename.concat d "pack.json" in
      if Sys.file_exists manifest then Result.to_option (of_manifest ~dir:d (Proc.read_file manifest)) else None)
    entries

let rec has_extension exts dir =
  let entries = try Array.to_list (Sys.readdir dir) with Sys_error _ -> [] in
  List.exists
    (fun e ->
      let p = Filename.concat dir e in
      if try Sys.is_directory p with Sys_error _ -> false then e <> "" && e.[0] <> '.' && has_extension exts p
      else List.mem (Filename.extension e) exts)
    entries

let choose ?name packs ~source_dir =
  match name with
  | Some n ->
      Option.to_result ~none:(Printf.sprintf "no language pack named %S is installed" n)
        (List.find_opt (fun p -> p.name = n) packs)
  | None ->
      Option.to_result
        ~none:(Printf.sprintf "no installed language pack recognises the files under %s" source_dir)
        (List.find_opt (fun p -> has_extension p.extensions source_dir) packs)

let request ?files ~verb ~root ~repo (s : Schematic.t) (c : Schematic.config) =
  let files = match files with None -> [] | Some paths -> [ ("files", `List (List.map (fun p -> `String p) paths)) ] in
  `Assoc
    ([ ("protocol", `Int protocol); ("verb", `String verb);
      ("project", `Assoc [ ("name", `String s.name); ("root", `String root); ("repo", `String repo); ("package", `String s.package) ]);
      ("schematic", s.raw); ("config", c.raw_config) ] @ files)

(* A pack answers with JSON on its output stream, and one that ended badly may have answered all the same, so what
   it printed is read here whichever way it ended. *)
let printed_by (r : (Proc.output, Proc.failure) result) : Proc.output =
  match r with Ok printed -> printed | Error (f : Proc.failure) -> f.printed

(* How it ended, in words, for a pack that did not end well: what the answer is judged against when it holds no answer. *)
let badly (r : (Proc.output, Proc.failure) result) : string option =
  match r with Ok _ -> None | Error f -> Some (Proc.failure_line f)

let call pack ~verb req =
  match pack.command with
  | [] -> Error "the pack has no command"
  | prog :: args -> (
      let answered = Proc.run ~stdin:(Jx.to_line req ^ "\n") prog (args @ [ verb ]) in
      let badly = badly answered in
      let said = Option.value badly ~default:"" in
      match Jx.parse (printed_by answered).Proc.out with
      | Error _ -> Error (Printf.sprintf "pack %s %s: no JSON answer. %s" pack.name verb said)
      | Ok j -> (
          match Jx.str_opt j "error" with
          | Some e -> Error (Printf.sprintf "pack %s %s: %s" pack.name verb e)
          | None when Option.is_some badly -> Error (Printf.sprintf "pack %s %s: %s" pack.name verb said)
          | None -> Ok j))
