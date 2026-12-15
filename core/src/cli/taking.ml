open Resolving

type ask = {
  p : Project.t;
  prefix : string;
  card : string;
  agent : string;
  message : string;
  clauses : string;
  verify : bool;
  cheap : bool;
  leave : bool;
  tool : string;
  entry : string;
  worked : (string * float) list;
}

(* A command that ends with its words on the output stream, and this status. *)
exception Refused of int

let printf = Printf.printf

(* The text before the first [sep] and after it, or none. *)
let cut_at sep s =
  let n = String.length sep in
  let rec find i = if i + n > String.length s then None else if String.sub s i n = sep then Some (String.sub s 0 i, String.sub s (i + n) (String.length s - i - n)) else find (i + 1) in
  find 0

let record a body say =
  match Board.record ~follow:[ State.follower ~worked:a.worked a.p ] a.p.repo ~project:a.p.schematic.name { Board.author = a.agent; body; say } with
  | Ok _ -> () | Error e -> prerr_endline ("p8b: " ^ e)

let refuse code lines = List.iter print_endline lines; raise (Refused code)

(* The folders of the projects nested in this one: no card here holds a file in them. *)
let nested a =
  let marks = String.split_on_char '\000' (git a.p.root [ "ls-files"; "-z"; "--cached"; "--others"; "--exclude-standard"; "--"; ":(glob)**/.p8/schematic.json" ]) in
  let mark = "/.p8/schematic.json" in
  List.filter_map (fun f -> if String.ends_with ~suffix:mark f then Some (String.sub f 0 (String.length f - String.length mark)) else None) marks

let module_of a inner path =
  if List.exists (fun n -> String.starts_with ~prefix:(n ^ "/") path) inner then None
  else match Ownership.owners a.p.schematic path with m :: _ -> Some m | [] -> None

let leased (c : Card_types.card) =
  if c.status = Card_types.Doing || (c.status = Card_types.Open && c.handed_back <> None) then Option.value c.files ~default:[] else []

(* Every changed file with its module and the card in someone's hands that holds it, as the folder stands. *)
let changes a cards =
  let inner = nested a in
  let doing = List.sort (fun (x : Card_types.card) (y : Card_types.card) -> compare x.id y.id) (List.filter (fun (c : Card_types.card) -> c.status = Card_types.Doing) cards) in
  let paths = List.sort_uniq compare (Folder.changed ~prefix:a.prefix (git a.p.repo [ "status"; "--porcelain"; "-z"; "-uall" ])) in
  let paths = List.filter (fun f -> not (List.exists (fun n -> String.starts_with ~prefix:(n ^ "/") f) inner)) paths in
  let holder path m =
    match List.find_opt (fun (c : Card_types.card) -> List.mem path (leased c)) doing with
    | Some c -> Some c
    | None -> List.find_opt (fun (c : Card_types.card) -> m <> None && List.mem (Option.get m) c.surface) doing
  in
  List.map (fun path -> let m = module_of a inner path in (path, m, holder path m)) paths

let say_unheld a ~hole ~free =
  List.iter (fun (f, m) -> printf "%s: in the module %s, which no card holds, not committed\n    extend your box with: p8 claim %s --module %s --agent %s --why \"...\"\n" f m a.card m a.agent) free;
  List.iter (fun f -> printf "%s: in no box, not committed\n    a hole in the schematic. Record it: p8 need .p8/schematic.json --agent %s --why \"...\"\n" f a.agent) hole;
  refuse 4 [ "p8: nothing was committed. Take the module, or commit with --leave-unowned if your work does not need these files." ]

(* A changed file in no module, or in a module no card holds, stops the commit unless the agent said to leave it. *)
let refuse_unheld a found =
  let declared = Ownership.declared a.p.schematic in
  let hole = List.filter_map (fun (f, m, c) -> if (declared && m = None) || (c = None && not declared) then Some f else None) found in
  let free = List.filter_map (fun (f, m, c) -> match (m, c) with Some m, None when declared -> Some (f, m) | _ -> None) found in
  if hole <> [] || free <> [] then begin
    record a (Event_types.Unowned_dirty { agent = a.agent; paths = hole @ List.map fst free }) (sprintf "%s saw changes in no box" a.agent);
    if a.leave then printf "left %d files for other cards. p8 who names where each falls.\n" (List.length hole + List.length free)
    else say_unheld a ~hole ~free
  end;
  hole

(* A file the card never put was edited in place: the commit takes only finished files. *)
let put_only a paths =
  let book = Ledger.read a.p a.card and now = Ledger.hashes a.p.root paths and ours = Ledger.written a.p in
  let put f = match List.assoc_opt f book with Some e -> e.put = Some (Option.value (List.assoc f now) ~default:Ledger.gone) | None -> false in
  let by_command f = List.assoc f now <> None && List.assoc_opt f ours = List.assoc f now in
  let loose = List.filter (fun f -> not (put f || by_command f)) paths in
  if loose <> [] then begin
    List.iter (fun f -> printf "%s: edited in place in the shared folder, never put, not committed\n" f) loose;
    record a (Event_types.In_place { agent = a.agent; card = a.card; paths = loose }) "in_place";
    refuse 4 [ "p8: the shared folder holds finished files only. Open a file with p8 open " ^ a.card ^ " <path>, edit the copy and p8 put it.";
                 "p8: nothing was committed, because a commit takes only files that were put. p8 open takes each of these as it stands." ]
  end

(* What the schematic check says of these files as they stand, before anything is written. [PHIL-22] *)
let refuse_cheaply a paths =
  let lines = match Contract.check a.p with
    | Ok { violations = []; _ } -> []
    | Ok { violations; _ } -> List.concat_map (String.split_on_char '\n') (Contract.outcome violations).detail
    | Error why -> [ "p8: " ^ why ] in
  let rec split s = match cut_at ", " s with Some (x, rest) -> x :: split rest | None -> [ s ] in
  let about l =
    let named = split (match cut_at ": " l with Some (x, _) -> x | None -> l) in
    List.exists (fun p -> List.exists (fun n -> n = p || String.starts_with ~prefix:(p ^ ":") n) named) paths in
  match List.filter about lines with
  | [] -> ()
  | found -> refuse 5 (found @ [ "p8: nothing was committed, nothing is left staged, and your files are open where you left them. This was judged in the folder as it stands, before anything was written: no commit was made, no clean copy was built and no test was run. Fix these and commit again." ])

(* The files this commit takes, read off one look at the folder, after the cheapest checks they must pass. *)
let taken a (card : Card_types.card) =
  let cards = match Board.cards a.p.repo ~project:a.p.schematic.name with Ok cs -> cs | Error e -> raise (Stop ("p8: " ^ e)) in
  let found = changes a cards in
  let hole = refuse_unheld a found in
  let others = List.concat_map leased (List.filter (fun (c : Card_types.card) -> c.id <> a.card) cards) in
  let mine = List.filter_map (fun (f, m, _) -> match m with Some m when List.mem m card.surface && not (List.mem f others || List.mem f hole) -> Some f | _ -> None) found in
  if mine = [] then raise (Stop "p8: nothing changed inside your box");
  put_only a mine;
  if a.verify && a.cheap then refuse_cheaply a mine;
  mine
