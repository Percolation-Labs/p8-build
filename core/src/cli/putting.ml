open Resolving
open Taking
open Opening

(* ---- a module's contract: what a change to it breaks ---- *)

let blank = function ' ' | '\t' | '\n' | '\r' | '\012' -> true | _ -> false
let ident c = match c with 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '\'' -> true | _ -> false
let rec find sep s i = if i + String.length sep > String.length s then None else if String.sub s i (String.length sep) = sep then Some i else find sep s (i + 1)
let folded s = String.concat " " (List.filter (( <> ) "") (String.split_on_char ' ' (String.map (fun c -> if blank c then ' ' else c) s)))

let cut_at sep s = Option.map (fun i -> (String.sub s 0 i, String.sub s (i + String.length sep) (String.length s - i - String.length sep))) (find sep s 0)

(* The text with each comment left out, from its opening to the first close after it. *)
let rec uncommented s =
  match cut_at "(*" s with
  | None -> s
  | Some (before, rest) -> before ^ (match cut_at "*)" rest with Some (_, after) -> uncommented after | None -> "(*" ^ rest)

let rec skip s j = if j < String.length s && blank s.[j] then skip s (j + 1) else j
let rec over ok s k = if k < String.length s && ok s.[k] then over ok s (k + 1) else k

(* The name an item declares, read after its keyword: past nonrec and its type parameters, the first lowercase word. *)
let rec item_name s i =
  let n = String.length s and w c = ident c && c <> '\'' in
  let param e = if e < n && blank s.[e] then item_name s (skip s e) else None in
  if i >= n then None
  else match s.[i] with
    | 'a' .. 'z' | '_' ->
        let e = over ident s i in
        if String.sub s i (e - i) = "nonrec" && e < n && blank s.[e] then item_name s (skip s e) else Some (String.sub s i (e - i))
    | '(' -> Option.bind (String.index_from_opt s i ')') (fun e -> param (e + 1))
    | '\'' -> let e = over w s (i + 1) in if e = i + 1 then None else param e
    | c when w c -> param (over w s i)
    | _ -> None

let kinds = [ "val"; "type"; "exception"; "module"; "external" ]

let item_at s i k =
  let n = String.length k in
  if i + n < String.length s && String.sub s i n = k && blank s.[i + n] then Option.map (fun name -> (i, k ^ " " ^ name)) (item_name s (skip s (i + n))) else None

(* Every value, type, exception and module an interface declares, with its declaration, comments left out and spaces folded. *)
let mli_names text =
  let s = uncommented text in
  let starts = List.concat (List.init (String.length s) (fun i -> if i = 0 || s.[i - 1] = '\n' then List.filter_map (item_at s i) kinds else [])) in
  List.mapi (fun j (i, key) -> let e = match List.nth_opt starts (j + 1) with Some (e, _) -> e | None -> String.length s in (key, folded (String.sub s i (e - i)))) starts

(* The names a change removed or changed, never one it only added. *)
let broken before after = let last l n = List.assoc_opt n (List.rev l) in List.exists (fun (n, _) -> last after n <> last before n) before

let promised (a : Taking.ask) folder paths =
  match Facts.gather a.p ~folder paths with
  | Ok f -> List.map (fun (s : Facts.source) -> (s.path, Option.value s.promises ~default:[])) f.sources
  | Error e -> raise (Stop ("p8: " ^ e))

(* The modules whose contract the changed files change, each once, in the order of the files. *)
let contracts_changed a changed =
  let home = Ledger.space a.p a.card in
  let there root f = Facts.is_file (Filename.concat root f) in
  let shared = List.filter (fun f -> there a.p.root f && (Filename.check_suffix f ".mli" || Filename.check_suffix f ".py")) changed in
  let py root = promised a root (List.filter (fun f -> Filename.check_suffix f ".py" && there root f) shared) in
  let old_py = py a.p.root and new_py = py home in
  let names root py f = if not (there root f) then [] else if Filename.check_suffix f ".mli" then mli_names (Proc.read_file (Filename.concat root f)) else Option.value (List.assoc_opt f py) ~default:[] in
  let mods = List.filter_map (fun f -> if broken (names a.p.root old_py f) (names home new_py f) then module_of a f else None) shared in
  List.fold_left (fun acc m -> if List.mem m acc then acc else acc @ [ m ]) [] mods

(* ---- the asks before a put ---- *)

(* Each module a changed file is in that the card lacks, asked through the one decision of claim and extend. [LEASE-5] *)
let ask_modules a (card : Card_types.card) changed =
  let wanted = List.fold_left (fun acc f -> match module_of a f with Some m when not (List.mem m card.surface || List.mem m acc) -> acc @ [ m ] | _ -> acc) [] changed in
  List.iter (fun m ->
      let these = String.concat ", " (List.filter (fun f -> module_of a f = Some m) changed) in
      try ignore (asked a [ "extend"; a.card; m; "--why"; "p8 put writes " ^ these ])
      with e -> printf "p8: nothing was put. The put needed the module %s for %s.\n" m these; raise e) wanted;
  if wanted = [] then card else snd (Committing.held a)

let ask_files a (card : Card_types.card) changed =
  let mine = Option.value card.files ~default:[] in
  match List.filter (fun f -> not (List.mem f mine) && derived a f = None) changed with [] -> () | want -> ignore (asked a ([ "open"; a.card ] @ files want))

let ask_contracts a changed =
  match contracts_changed a changed with
  | [] -> ()
  | mods ->
      printf "this put changes the contract of %s, so it asks for the contract lease.\n" (String.concat ", " mods);
      ignore (asked a ([ "open"; a.card ] @ List.concat_map (fun m -> [ "--contract"; m ]) mods))

(* ---- what the put may not break ---- *)

(* One line for each file of .p8 after which the p8 that runs here could not read the project. [TOOL-16] *)
let unreadable a moving =
  let home = Ledger.space a.p a.card in
  let project = List.filter (fun f -> String.starts_with ~prefix:".p8/" f) moving in
  let not_json = List.filter_map (fun f ->
      let full = Filename.concat home f in
      if Filename.check_suffix f ".json" && Facts.is_file full then Result.fold ~ok:(fun _ -> None) ~error:(fun e -> Some (sprintf "%s: not JSON: %s" f e)) (Jx.parse (Proc.read_file full)) else None) project in
  if project = [] || not_json <> [] then not_json
  else
    let top = Ledger.fresh_dir (Filename.get_temp_dir_name ()) "p8-put-" in
    Fun.protect ~finally:(fun () -> ignore (Sys.command (Filename.quote_command "rm" [ "-rf"; top ]))) (fun () ->
        Proc.mkdir_p (Filename.concat top ".p8");
        let own = Filename.concat a.p.root ".p8" in
        Array.iter (fun n -> let from = Filename.concat own n in if Filename.check_suffix n ".json" && Facts.is_file from then Proc.write_file (Filename.concat top (".p8/" ^ n)) (Proc.read_file from)) (Sys.readdir own);
        List.iter (fun f -> let mine = Filename.concat home f and there = Filename.concat top f in
                    if Facts.is_file mine then (Proc.mkdir_p (Filename.dirname there); Proc.write_file there (Proc.read_file mine)) else if Sys.file_exists there then Sys.remove there) project;
        let drawn = match Jx.parse (Proc.read_file (Filename.concat top ".p8/schematic.json")) with Ok (`Assoc kv) -> List.mem_assoc "modules" kv | _ -> false in
        match Schematic.load top with
        | Error e -> [ sprintf "%s: the p8 that runs here cannot read the project with it. %s" (String.concat ", " project) e ]
        | Ok _ when not drawn -> [ sprintf "%s: the p8 that runs here cannot read the project with it. It draws no modules." (String.concat ", " project) ]
        | Ok _ -> [])

let over_the_caps a moving =
  let home = Ledger.space a.p a.card in
  match List.filter (fun f -> Facts.is_file (Filename.concat home f)) moving with
  | [] -> []
  | there -> (
      match Contract.check_caps a.p ~folder:home there with
      | Ok { violations = []; _ } -> []
      | Ok { violations; _ } -> List.concat_map (String.split_on_char '\n') (Contract.outcome violations).detail
      | Error e -> raise (Stop ("p8: " ^ e)))

(* The files of the scratch space no put carries because they were never opened, and Git does not ignore. [TXN-22] *)
let say_never_opened a opened =
  let loose = List.filter (fun f -> not (List.mem f opened)) (Ledger.files_in (Ledger.space a.p a.card) "") in
  let ignored = if loose = [] then [] else lines (Result.value (run ~stdin:(String.concat "\n" loose ^ "\n") a.p.root [ "check-ignore"; "--stdin" ]) ~default:"") in
  match List.filter (fun f -> not (List.mem f ignored)) loose with
  | [] -> ()
  | loose ->
      printf "not put: %d files in your scratch space were never opened, so no put and no commit takes them:\n" (List.length loose);
      List.iter (printf "  %s\n") loose;
      printf "Open them where they stand, what you wrote is kept, and put again: p8 open %s %s --agent %s\n" a.card (String.concat " " (List.map Opening.quoted loose)) a.agent

let blob_of (a : Taking.ask) home f =
  let full = Filename.concat home f in
  if not (Facts.is_file full) then { Landing.path = f; blob = None; mode = 0o644 }
  else { Landing.path = f; blob = Some (line a.p.root [ "hash-object"; "-w"; "--no-filters"; "--"; full ]); mode = (if (Unix.stat full).st_perm land 0o100 <> 0 then 0o755 else 0o644) }

(* What stops a put whole: a file no card or not this card may write, or one edited in place since it was opened. *)
let not_held a (card : Card_types.card) ~shared ~base moving =
  let outside = List.filter_map (fun f -> match module_of a f with Some m when not (List.mem m card.surface) -> Some (sprintf "%s: in the module %s, which your card does not hold" f m) | _ -> None) moving in
  let fault = List.filter_map (fun f -> if List.assoc f shared <> base f then Some (f ^ ": fault line: the shared file changed since you opened it, and you are its one holder. Somebody edited it in place.") else None) moving in
  in_no_module a moving @ outside @ fault

let refused_whole a home ~mine moving =
  (match over_the_caps a (List.filter (fun f -> List.assoc f mine <> None) moving) with [] -> ()
   | over -> refuse a over ~why:(sprintf "p8: nothing was put, because p8 commit would refuse these. Fix the copies in %s and put them again. A branch is an if, a loop, a try, a with, an and or an or, and a comprehension counts as one." home) "put");
  match unreadable a moving with [] -> ()
  | bad -> refuse a bad ~why:"p8: nothing was put, because every agent's p8 here would fail. To change the form of a file p8 reads, first commit a tool that reads both forms, and change the file after." "put"

(* The transaction, the shared folder held still: every changed file lands at once, or the put is refused whole. *)
let landed a (card : Card_types.card) book =
  let home = Ledger.space a.p a.card and paths = List.map fst book in
  let mine = Ledger.hashes home paths and shared = Ledger.hashes a.p.root paths in
  let base f = (List.assoc f book).Ledger.base in
  let moving = List.filter (fun f -> List.assoc f mine <> base f) paths in
  if moving = [] then (say_never_opened a paths; raise (Stop (sprintf "p8: nothing to put. No open file of %s differs from the shared one. Open one with p8 open." a.card)));
  (match not_held a card ~shared ~base moving with [] -> () | bad -> refuse a bad "put");
  refused_whole a home ~mine moving;
  (match Landing.land_all a.p (List.map (blob_of a home) moving) with Ok () -> () | Error e -> raise (Stop e));
  let after (f, (e : Ledger.entry)) = if List.mem f moving then (f, { Ledger.base = List.assoc f mine; put = Some (Option.value (List.assoc f mine) ~default:Ledger.gone) }) else (f, e) in
  Ledger.keep a.p a.card (List.map after book);
  List.map (fun f -> (f, List.assoc f mine = None)) moving

let put (t : Opening.t) =
  let a = t.a and t0 = Unix.gettimeofday () in
  let _, card = Committing.held a in
  let book = Ledger.read a.p a.card in
  let mine = Ledger.hashes (Ledger.space a.p a.card) (List.map fst book) in
  let changed = List.filter_map (fun (f, (e : Ledger.entry)) -> if List.assoc f mine <> e.base then Some f else None) book in
  let card = ask_modules a card changed in
  ask_files a card changed;
  ask_contracts a changed;
  let moved = Landing.holding a.p "landing.lock" (fun () -> landed a card book) in
  let secs = Unix.gettimeofday () -. t0 in
  record a (Event_types.Put { agent = a.agent; card = a.card; files = List.length moved; secs = Float.round (secs *. 1000.) /. 1000. }) (sprintf "%s put %d files on %s" a.agent (List.length moved) a.card);
  printf "put %d files into the shared folder in one step, in %.2fs:\n" (List.length moved) secs;
  List.iter (fun (f, gone) -> printf "  %s%s\n" f (if gone then "  (removed)" else "")) moved;
  say_never_opened a (List.map fst book);
  printf "Commit exactly these: p8 commit %s --agent %s -m \"...\"\n" a.card a.agent

let main words = match Opening.parse words with Error e -> prerr_endline ("p8b: " ^ e); 2 | Ok t -> Opening.ended (fun () -> put t)
