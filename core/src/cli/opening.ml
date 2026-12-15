open Resolving
open Taking

type t = { a : Taking.ask; paths : string list; flags : string list; every : float; command : string list }

let usage =
  [ ("open", "open <card> <path>... --agent A [--close | --wait [--every S] | --look]: copy files into the card's scratch space once the lease grants them; --close gives them back, --wait and --look wait for them");
    ("put", "put <card> --agent A: every open file of the card that differs from the shared one, into the shared folder in one step");
    ("try", "try <card> --agent A [-- COMMAND...]: run a command in a view of the last commit with everyone's finished files and the card's copies over it") ]

(* A path as one form names it: no empty part, no [.], and [..] taken back. *)
let norm path =
  let step acc = function "" | "." -> acc | ".." -> (match acc with _ :: up -> up | [] -> []) | part -> part :: acc in
  String.concat "/" (List.rev (List.fold_left step [] (String.split_on_char '/' path)))

let flagged = [ "--wait"; "--look"; "--close" ]

let parse words =
  let rec go pos opts flags every = function
    | [] -> Ok (List.rev pos, List.rev opts, flags, every, [])
    | "--" :: command -> Ok (List.rev pos, List.rev opts, flags, every, command)
    | f :: rest when List.mem f flagged -> go pos opts (f :: flags) every rest
    | "--every" :: s :: rest -> Option.fold ~none:(Error "--every takes seconds") ~some:(fun e -> go pos opts flags e rest) (float_of_string_opt s)
    | k :: v :: rest when String.length k > 1 && k.[0] = '-' -> go pos (v :: k :: opts) flags every rest
    | w :: rest -> go (w :: pos) opts flags every rest
  in
  let read (pos, opts, flags, every, command) =
    match pos with
    | [] -> Error "say which card: p8b open|put|try <card> --agent A"
    | card :: paths ->
        let uniq = List.fold_left (fun acc p -> if List.mem p acc then acc else acc @ [ p ]) [] (List.map norm paths) in
        Result.map (fun a -> { a; paths = uniq; flags; every; command }) (Committing.ask_of (card :: opts))
  in
  Result.bind (go [] [] [] 2.0 words) read

(* What a command prints while it runs, kept back: the words, and what [f] answered. *)
let kept_back f =
  flush stdout;
  let file = Filename.temp_file "p8-said-" ".txt" in
  let fd = Unix.openfile file [ Unix.O_WRONLY; Unix.O_TRUNC ] 0o600 and saved = Unix.dup Unix.stdout in
  Unix.dup2 fd Unix.stdout;
  let got = Fun.protect ~finally:(fun () -> flush stdout; Unix.dup2 saved Unix.stdout; Unix.close saved; Unix.close fd) f in
  let said = Proc.read_file file in
  Sys.remove file; (got, said)

(* Ask the one lease decision, as p8b claim, extend, open and release do. What it says is printed now, or answered when [later]. *)
let asked ?(later = false) a words =
  match Asking.parse (words @ [ "--agent"; a.agent; "--project"; a.p.root; "--tool"; a.entry ]) with
  | Error e -> raise (Stop ("p8b: " ^ e))
  | Ok (_, ask) ->
      let rc, said = if later then kept_back (fun () -> Asking.run a.p { ask with worked = a.worked }) else (Asking.run a.p { ask with worked = a.worked }, "") in
      if rc <> 0 then (print_string said; raise (Refused rc));
      said

let quoted f = if f <> "" && String.for_all (function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '@' | '%' | '+' | '=' | ':' | ',' | '.' | '/' | '-' | '_' -> true | _ -> false) f then f
  else "'" ^ String.concat "'\"'\"'" (String.split_on_char '\'' f) ^ "'"
let files paths = List.concat_map (fun f -> [ "--file"; f ]) paths
let module_of (a : Taking.ask) path = match Ownership.owners a.p.schematic path with m :: _ -> Some m | [] -> None

let derived (a : Taking.ask) path =
  List.find_map (fun m -> match Jx.field (Jx.field m "derived") path with `String c -> Some c | _ -> None) (Jx.list a.p.schematic.raw "modules")

let changed (a : Taking.ask) = Folder.changed ~prefix:a.prefix (git a.p.repo [ "status"; "--porcelain"; "-z"; "-uall" ])

(* Say why nothing was done, record it, and end with status 4. *)
let refuse a lines ?(why = "") what =
  List.iter print_endline lines;
  record a (Event_types.Put_refused { agent = a.agent; card = a.card; why = lines }) (sprintf "%s was refused a %s on %s" a.agent what a.card);
  if why <> "" then print_endline why
  else printf "p8: nothing was %s. Only the holder of a file's module writes it. Ask for what you need in it: p8 need <path> --agent %s --why \"...\"\n" what a.agent;
  raise (Refused 4)

let in_no_module a paths = List.filter_map (fun f -> if module_of a f = None then Some (f ^ ": in no module, so no card can hold it") else None) paths

(* A path that is no file while words of it are: several paths given as one word, as a shell that does not split a variable gives them. *)
let joined (a : Taking.ask) paths =
  let file f = let f = Filename.concat a.p.root f in Sys.file_exists f && not (Sys.is_directory f) in
  let words p = List.filter (( <> ) "") (String.split_on_char ' ' (String.map (function '\n' | '\t' | '\r' -> ' ' | c -> c) p)) in
  List.filter_map (fun p ->
      match List.filter file (words p) with
      | [] -> None
      | _ when List.length (words p) < 2 || Sys.file_exists (Filename.concat a.p.root p) -> None
      | there -> Some (sprintf "p8: '%s' is no file, and these words of it are: %s. Give each path as a word of its own." (String.escaped p) (String.concat ", " there))) paths

(* For each file in a module the card does not hold yet, that the put asks for it, and who works there now. *)
let say_wanted a (card : Card_types.card) paths =
  let cards = match Board.cards a.p.repo ~project:a.p.schematic.name with Ok cs -> cs | Error e -> raise (Stop ("p8: " ^ e)) in
  let doing = List.filter (fun (c : Card_types.card) -> c.status = Card_types.Doing) cards in
  List.iter (fun f -> match module_of a f with
      | Some m when not (List.mem m card.surface) ->
          let now = match Who.works ~holds:(Lease.holds doing) (List.sort compare doing) f (Some m) with
            | Some (c, h) -> sprintf "held now by %s on card %s" h c | None -> "held by no card now" in
          printf "%s: in the module %s, which your card does not hold yet (%s). p8 put asks the lease for it.\n" f m now
      | _ -> ()) paths

(* An open never copies from a stale base: where the trunk on origin changed a file being opened, the clone follows it first. [TXN-18] *)
let from_the_trunk a wanted leased =
  let rev r = String.trim (Result.value (run a.p.repo [ "rev-parse"; "-q"; "--verify"; r ^ "^{commit}" ]) ~default:"") in
  if wanted <> [] && Board_reach.has_origin a.p.repo then begin
    ignore (run a.p.repo [ "fetch"; "-q"; "origin"; "+refs/heads/main:refs/remotes/origin/main" ]);
    let mine = rev "HEAD" and theirs = rev "refs/remotes/origin/main" in
    let behind = theirs <> "" && mine <> theirs && Result.is_error (run a.p.repo [ "merge-base"; "--is-ancestor"; theirs; mine ]) in
    let moved = if behind then lines (git a.p.root ([ "diff"; "--name-only"; "--relative"; line a.p.repo [ "merge-base"; mine; theirs ]; theirs; "--" ] @ wanted)) else [] in
    if moved <> [] then begin
      printf "the trunk on origin changed %s since this clone last followed it, so the open follows it first.\n%!" (String.concat ", " moved);
      let rc = Following.main [ "--project"; a.p.root; "--agent"; a.agent; "--tool"; a.tool ] in
      if rc <> 0 then begin
        if leased <> [] then ignore (asked a ([ "release"; a.card; "--why"; "the open could not follow the trunk first" ] @ files leased));
        print_endline "p8: nothing was opened, and its leases went back: the files would have been copied from a stale base.";
        raise (Refused rc)
      end
    end
  end

let copied a book found loose f =
  let there = Filename.concat (Ledger.space a.p a.card) f in
  if List.mem_assoc f book then (printf "already open  %s\n" there; book)
  else begin
    let base = Option.join (List.assoc_opt f found) in
    Proc.mkdir_p (Filename.dirname there);
    if base <> None then Ledger.copy_in a.p a.card f;
    printf "%s  %s\n" (if base = None then "new   " else "opened") there;
    (* A file its holder opens as it stands in the shared folder is the holder's finished file from then on. *)
    book @ [ (f, { Ledger.base; put = (if List.mem f loose then base else None) }) ]
  end

let open_ t =
  let a = t.a in
  let _, card = Committing.held a in
  (match joined a t.paths with [] -> () | said -> raise (Stop (String.concat "\n" said)));
  (match in_no_module a t.paths with [] -> () | bad -> refuse a bad "opened");
  say_wanted a card t.paths;
  let book = Ledger.read a.p a.card in
  let asked_for = List.filter (fun f -> not (List.mem_assoc f book)) t.paths in
  let rebuilt = List.filter (fun f -> derived a f <> None) asked_for in
  let leased = List.filter (fun f -> not (List.mem f rebuilt)) asked_for in
  let granted = if leased = [] then "" else asked ~later:true a ([ "open"; a.card ] @ files leased) in
  from_the_trunk a asked_for leased;
  let found = Ledger.hashes a.p.root t.paths and loose = changed a in
  Ledger.keep a.p a.card (List.fold_left (fun book f -> copied a book found loose f) book t.paths);
  print_string granted;
  List.iter (fun f -> printf "%s: derived, so nobody holds it; a landing rebuilds it with: %s\n" f (Option.get (derived a f))) rebuilt;
  printf "Edit there. Run it over everyone's finished files: p8 try %s --agent %s -- <command>\n" a.card a.agent;
  printf "Put it in the shared folder in one step: p8 put %s --agent %s\n" a.card a.agent

(* A file as the last commit holds it, or its removal when the commit has none. *)
let trunk_version (a : Taking.ask) f =
  match String.split_on_char ' ' (List.hd (String.split_on_char '\t' (git a.p.root [ "ls-tree"; "HEAD"; "--"; f ]))) with
  | [ mode; "blob"; blob ] -> let m = int_of_string ("0o" ^ mode) in { Landing.path = f; blob = Some blob; mode = (if m = 0o120000 then m else m land 0o777) }
  | _ -> { Landing.path = f; blob = None; mode = 0o644 }

(* Close open files without putting them: one the card put goes back to the trunk's version, the copy is set aside, the lease goes back. [TXN-17] *)
let close t =
  let a = t.a in
  ignore (Committing.held a);
  let book = Ledger.read a.p a.card in
  Option.iter (fun f -> raise (Stop (sprintf "p8: %s is not open on card %s. Nothing was dropped." f a.card))) (List.find_opt (fun f -> not (List.mem_assoc f book)) t.paths);
  let undone = List.filter (fun f -> (List.assoc f book).Ledger.put <> None) t.paths in
  if undone <> [] then
    Landing.holding a.p "landing.lock" (fun () -> match Landing.land_all a.p (List.map (trunk_version a) undone) with Ok () -> () | Error e -> raise (Stop e));
  List.iter (fun f ->
      let aside = Ledger.set_aside (Ledger.space a.p a.card) f in
      printf "dropped  %s%s%s\n" f (if List.mem f undone then ", the trunk's version is back in the shared folder" else "")
        (match aside with Some x -> ", your copy kept at " ^ x | None -> "")) t.paths;
  Ledger.keep a.p a.card (List.filter (fun (f, _) -> not (List.mem f t.paths)) book);
  ignore (asked a ([ "release"; a.card; "--why"; "dropped" ] @ files t.paths))

let ended f = try f (); 0 with Stop said -> flush stdout; prerr_endline said; 1 | Refused rc -> flush stdout; rc

let main words =
  if List.mem "--file" words || List.mem "--contract" words then
    match Result.bind (Asking.parse ("open" :: words)) (fun (dir, a) -> Result.map (fun p -> (p, a)) (Project.load dir)) with
    | Ok (p, a) -> Asking.run p a
    | Error e -> prerr_endline ("p8b: " ^ e); 2
  else
    match parse words with
    | Error e -> prerr_endline ("p8b: " ^ e); 2
    | Ok t when t.paths = [] -> prerr_endline "p8b: say which files: p8b open <card> <path>... --agent A"; 2
    | Ok t -> ended (fun () -> if List.mem "--close" t.flags then close t else open_ t)
