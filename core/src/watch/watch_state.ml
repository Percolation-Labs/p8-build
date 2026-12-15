let ( let* ) = Result.bind

(* A line of git ls-tree is <mode> <kind> <hash>, a tab, then the name. *)
let named ~name l = match String.index_opt l '\t' with Some i -> String.sub l (i + 1) (String.length l - i - 1) = name | None -> false
let has listing ~name = List.exists (named ~name) (String.split_on_char '\n' listing)

let entries listing ~name ~line =
  let kept = List.filter (fun l -> l <> "" && not (named ~name l)) (String.split_on_char '\n' listing) in
  String.concat "\n" (kept @ [ line ]) ^ "\n"

let git ?stdin repo args =
  match Proc.run ?stdin "git" ("-C" :: repo :: args) with
  | Ok printed -> Ok (String.trim printed.Proc.out)
  | Error (f : Proc.failure) -> Error (Printf.sprintf "git %s: %s" (List.hd args) (String.trim f.printed.Proc.err))

(* The state file goes into the project's folder of the board, and that folder into the top of the board. *)
let tree (p : Project.t) ~at ~event =
  let repo = p.repo and project = p.schematic.name in
  let* m = Moment.read p ~at:(Some at) ~changed:[] ~event:(Some event) ~worked:[] in
  let* state = Result.map State.file (State.read m ~fresh:false) in
  let* blob = git ~stdin:state repo [ "hash-object"; "-w"; "--stdin" ] in
  let* top = git repo [ "ls-tree"; at ] in
  let* folder = if has top ~name:project then git repo [ "ls-tree"; at ^ ":" ^ project ] else Ok "" in
  let* inner = git ~stdin:(entries folder ~name:"state.json" ~line:("100644 blob " ^ blob ^ "\tstate.json")) repo [ "mktree" ] in
  git ~stdin:(entries top ~name:project ~line:("040000 tree " ^ inner ^ "\t" ^ project)) repo [ "mktree" ]
