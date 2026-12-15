open Resolving

let assoc = function `Assoc l -> l | _ -> []
let stop fmt = Printf.ksprintf (fun s -> raise (Stop s)) fmt
let read root path = let p = List.fold_left Filename.concat root path in try Proc.read_file p with Sys_error _ -> ""

(* The project's schematic, read once where it enters: a missing or broken one stops with what to do. *)
let schematic root =
  let path = List.fold_left Filename.concat root [ ".p8"; "schematic.json" ] in
  if not (Sys.file_exists path) then stop "p8 init: %s holds no project, so there is no founding to show. Found it first: p8 init %s" root root;
  match Jx.parse (Proc.read_file path) with Ok j -> j | Error e -> stop "p8 init: %s is not JSON (%s). Mend it before the founding can be shown." path e

(* The language's answer for this project: what a verb of the Python pack says, or the command stops. *)
let asked root verb more =
  let ( let* ) = Result.bind in
  let answer =
    let* s, c = Schematic.load root in
    let* dir = Option.to_result ~none:"no folder of language packs was found beside p8b" (Pack.packs_dir ()) in
    let* pack = Pack.choose ~name:"python" (Pack.installed dir) ~source_dir:root in
    let body = match Pack.request ~verb ~root ~repo:root s c with `Assoc l -> `Assoc (l @ more) | j -> j in
    Pack.call pack ~verb body in
  match answer with Ok j -> j | Error e -> stop "p8 init: the language pack could not answer %s: %s" verb e

(* Pure. The text cut at every [sub], as Python's split cuts it. *)
let split_on sub text =
  let n = String.length sub in
  let rec go from i acc =
    if i > String.length text - n then List.rev (String.sub text from (String.length text - from) :: acc)
    else if String.sub text i n = sub then go (i + n) (i + n) (String.sub text from (i - from) :: acc)
    else go from (i + 1) acc in
  go 0 0 []

let paragraphs text = List.filter (fun p -> String.trim p <> "" && not (String.starts_with ~prefix:"#" p)) (split_on "\n\n" text)

(* The settings the project set otherwise than our defaults, each with ours. *)
let differ root =
  let ours (s : Settings.t) = if s.default = `Null then `Int (Settings.processors ()) else s.default in
  let mine = match Jx.parse (read root [ ".p8"; "config.json" ]) with Ok (`Assoc g) -> g | _ -> [] in
  let one g (k, v) = match List.find_opt (fun (s : Settings.t) -> s.key = g ^ "." ^ k) Settings.all with
    | Some s when ours s <> v -> Some (sprintf "%s.%s = %s (ours: %s)" g k (Board_json.line v) (Board_json.line (ours s)))
    | _ -> None in
  List.concat_map (fun (g, vs) -> List.filter_map (one g) (assoc vs)) mine

(* The settings that differ from our defaults, the project's beliefs and refusals, and its language. *)
let soft root =
  let differ = differ root in
  let beliefs = match List.rev (split_on "## This project" (read root [ ".p8"; "contracts"; "philosophy.md" ])) with b :: _ -> String.trim b | [] -> "" in
  let words = List.filter (fun l -> String.trim l <> "") (List.tl (String.split_on_char '\n' (read root [ ".p8"; "contracts"; "language.md" ]))) in
  let indent = List.map (( ^ ) "  ") in
  ("Settings that differ from the P8 Build defaults" :: indent (if differ = [] then [ "none" ] else differ))
  @ ("" :: "Beliefs and refusals (.p8/contracts/philosophy.md, This project)" :: indent (if beliefs = "" then [] else String.split_on_char '\n' beliefs))
  @ ("" :: "Language (.p8/contracts/language.md)" :: indent words)

(* What the person accepts, in one screen: brief, settings, beliefs, language, modules, arrows and interfaces. *)
let screen root s =
  let built = List.filter_map (fun m -> if List.mem (Jx.str m "layer") [ "group"; "composition" ] then None else Some (Jx.str m "id")) (Jx.list s "modules") in
  let faces = Jx.field (asked root "faces" [ ("modules", `List (List.map (fun m -> `String m) built)) ]) "faces" in
  let face m = match Jx.strings faces m with [] -> "no operation yet" | ops -> String.concat "; " ops in
  let arrows = List.filter_map (function `List [ `String a; `String b ] -> Some (sprintf "%s uses %s" a b) | _ -> None) (Jx.list s "arrows") in
  let brief = match paragraphs (read root [ "README.md" ]) with p :: _ -> String.trim p | [] -> "(README.md has no first paragraph)" in
  [ "THE FOUNDING OF " ^ String.uppercase_ascii (Jx.str s "name"); ""; "Brief"; "  " ^ brief; "" ] @ soft root
  @ [ ""; "Modules: " ^ (if built = [] then "none yet" else String.concat ", " built); "Arrows:  " ^ (if arrows = [] then "none" else String.concat ", " arrows); ""; "Interfaces" ]
  @ List.map (fun m -> sprintf "  %s: %s" m (face m)) built @ [ ""; "Status: " ^ Jx.str s "status" ]

let today () = let t = Unix.localtime (Unix.time ()) in sprintf "%04d-%02d-%02d" (t.tm_year + 1900) (t.tm_mon + 1) t.tm_mday

(* The acceptance on the record first, so a schematic never says signed off when the record does not; then the schematic. *)
let sign root s name ~put =
  let p = match Project.load root with Ok p -> p | Error e -> stop "p8 init: %s" e in
  let status = sprintf "Signed off by %s on %s" name (today ()) in
  let body = Event_types.Accepted { agent = name; card = "6-acceptance"; text = sprintf "%s accepts the founding of %s" name (Jx.str s "name") } in
  (match Board.record ~follow:[ State.follower p ] p.repo ~project:p.schematic.name { Board.author = name; body; say = "accepted" } with
   | Ok true -> ()
   | Ok false -> stop "p8 init: the acceptance could not be put on the record, so the founding is not signed off."
   | Error e -> stop "p8 init: the acceptance could not be put on the record, so the founding is not signed off. The record said: %s" e);
  (match Board.sync p.repo with Ok _ -> () | Error why -> Finishing.stranded p why);
  put p [ (".p8/schematic.json", Board_json.in_order 2 (`Assoc (List.map (fun (k, v) -> if k = "status" then (k, `String status) else (k, v)) (assoc s))) ^ "\n") ];
  Printf.printf "\n%s. It is on the record. Commit it: p8 commit 6-acceptance --agent <you> -m \"project: %s accepts the founding\"\n" status name

(* Show the founding; with a name, record that this person accepts it and say so in the schematic's status. *)
let accept ~root ~name ~put =
  let s = schematic root in
  print_endline (String.concat "\n" (screen root s));
  if name = "" then print_endline "\nTo accept it: p8 init . --accept \"<your name>\""
  else if List.length (Jx.list s "modules") <= 3 then
    stop "p8 init: there are no modules yet, so there is nothing to accept. The founding cards before 6-acceptance come first: p8 status --cards lists them, starting with p8 claim 1-brief --agent <you>."
  else sign root s name ~put
