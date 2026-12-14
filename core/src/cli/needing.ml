let ( let* ) = Result.bind
let sprintf = Printf.sprintf
let usage = ("needs", "needs [--all] [--json]: the needs nobody took, by file, or with --all every need and where it stands")

type ask = { dir : string; all : bool; json : bool }

let rec parse a = function
  | [] -> Ok a
  | "--project" :: dir :: rest -> parse { a with dir } rest
  | "--all" :: rest -> parse { a with all = true } rest
  | "--json" :: rest -> parse { a with json = true } rest
  | word :: _ -> Error ("unknown or incomplete option " ^ word)

type group = { path : string option; module_ : string option; works : (string * string) option; needs : Needs.t list }

(* The card that works at a file: the one that leases it, else the first in hand whose surface has its module. *)
let works ~holds (cards : Card_types.card list) file module_ =
  let in_hand (c : Card_types.card) = c.status = Doing && Option.fold ~none:false ~some:(fun m -> List.mem m c.surface) module_ in
  match List.find_opt (fun (h : Lease.hold) -> h.thing = Lease.File file) holds with
  | Some h -> Some (h.card, h.holder)
  | None -> Option.map (fun (c : Card_types.card) -> (c.id, Option.value c.owner ~default:"?")) (List.find_opt in_hand cards)

(* The folders of the projects nested in this one: no module here owns a file of theirs. *)
let nested (p : Project.t) =
  let asked = [ "ls-files"; "--cached"; "--others"; "--exclude-standard"; "--"; ":(glob)**/.p8/schematic.json" ] in
  Result.map (fun out -> List.filter (( <> ) "") (Git.roots_of_listing out)) (Git.read p.root asked)

let grouped (p : Project.t) ~nested (m : Moment.t) needs =
  let holds = Lease.holds m.cards in
  let group path =
    let inside file = List.exists (fun n -> String.starts_with ~prefix:(n ^ "/") file) nested in
    let owner file = if inside file then None else List.nth_opt (Ownership.owners p.schematic file) 0 in
    let module_ = Option.bind path owner in
    { path; module_; works = Option.bind path (fun f -> works ~holds m.cards f module_); needs = List.filter (fun (n : Needs.t) -> n.path = path) needs }
  in
  let name = Option.value ~default:"(no file named)" in
  List.map group (List.sort (fun a b -> compare (name a) (name b)) (List.sort_uniq compare (List.map (fun (n : Needs.t) -> n.path) needs)))

let to_json g =
  let o = Option.fold ~none:`Null ~some:(fun s -> `String s) in
  `Assoc [ ("path", o (Some (Option.value g.path ~default:"(no file named)"))); ("module", o g.module_); ("card", o (Option.map fst g.works)); ("holder", o (Option.map snd g.works));
      ("needs", `List (List.map Needs.to_json g.needs)) ]

let words ~all g =
  let held = match g.works with Some (card, holder) -> sprintf "held by %s on card %s" holder card | None -> "nobody holds it" in
  let falls = match g.module_ with Some m -> sprintf "module %s, %s" m held | None -> "in no module" in
  let one (n : Needs.t) =
    let at = Unix.gmtime n.t in
    sprintf "  %s %s at %02d:%02d: %s%s" n.id n.agent at.tm_hour at.tm_min n.why (if all then sprintf " [%s]" (Needs.state n) else "") in
  sprintf "%s: %s" (Option.value g.path ~default:"(no file named)") falls :: List.map one g.needs

let count ~all needs groups =
  match (needs, all) with
  | [], true -> "no needs on the record"
  | [], false -> "no unclaimed needs"
  | _ ->
      sprintf "%d needs on %d files%s" (List.length needs) (List.length groups)
        (if all then "" else ", none of them taken. Take a file's needs with p8 take <path> --agent <you>, or one with p8 take --need <id> --agent <you>")

let answer a =
  let* p = Project.load a.dir in
  let* at = Board_git.tip p.repo Board_git.board in
  let* m = Moment.read p ~at ~changed:[] ~event:None ~worked:[] in
  let* needs = Needs.read m in
  let needs = if a.all then needs else List.filter Needs.unclaimed needs in
  let* nested = nested p in
  let groups = grouped p ~nested m needs in
  Ok (if a.json then Board_json.pretty (`List (List.map to_json groups)) else String.concat "\n" (List.concat_map (words ~all:a.all) groups @ [ count ~all:a.all needs groups ]))

let main words =
  match Result.bind (parse { dir = "."; all = false; json = false } words) answer with
  | Ok said -> print_endline said; 0
  | Error e -> prerr_endline ("p8b: " ^ e); 2
