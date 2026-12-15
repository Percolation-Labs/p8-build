open Resolving
open Taking

let zero = String.make 40 '0'
let head a = match run a.p.repo [ "rev-parse"; "-q"; "--verify"; "HEAD^{commit}" ] with Ok h when String.trim h <> "" -> String.trim h | _ -> zero

(* A line of a trailer paragraph, or one that goes on from the line above. *)
let trailer_line l =
  let n = String.length l in
  let rec key i = i < n && (match l.[i] with 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' -> key (i + 1) | ':' -> i + 1 < n && l.[i + 1] = ' ' && i + 2 < n && l.[i + 2] <> ' ' | _ -> false) in
  let rec indented i = i < n && (if l.[i] = ' ' || l.[i] = '\t' then indented (i + 1) else i > 0) in
  (n > 0 && (match l.[0] with 'A' .. 'Z' | 'a' .. 'z' -> key 1 | _ -> false)) || indented 0

(* The message of the commit: the trailers p8 reads come last, in one paragraph with any the writer ended it with. *)
let spec a =
  let m = String.trim a.message in
  let subject, rest = match String.index_opt m '\n' with Some i -> (String.sub m 0 i, String.sub m (i + 1) (String.length m - i - 1)) | None -> (m, "") in
  let body = if String.trim rest = "" then "" else "\n\n" ^ (let i = ref 0 in while !i < String.length rest && rest.[!i] = '\n' do incr i done; String.sub rest !i (String.length rest - !i)) in
  let last = List.fold_left (fun para l -> if String.trim l = "" then [] else para @ [ l ]) [] (String.split_on_char '\n' (String.trim body)) in
  let own = body <> "" && List.for_all trailer_line last in
  sprintf "%s%s%sCard: %s\nAgent: %s%s" subject body (if own then "\n" else "\n\n") a.card a.agent (if a.clauses = "" then "" else "\nClauses: " ^ a.clauses)

let identity who = List.concat_map (fun r -> [ sprintf "GIT_%s_NAME=%s" r who; sprintf "GIT_%s_EMAIL=%s@p8.local" r who ]) [ "AUTHOR"; "COMMITTER" ]

(* The commit of these files on top of before, made in an index of its own, so neither the trunk nor the shared index moves. *)
let built (p : Project.t) ~agent ~message mine before =
  let own = Ledger.fresh_dir (Filename.concat p.git_dir "p8") "index-" in
  let env = sprintf "GIT_INDEX_FILE=%s" (Filename.concat own "index") :: identity agent in
  Fun.protect ~finally:(fun () -> ignore (Sys.command (Filename.quote_command "rm" [ "-rf"; own ]))) (fun () ->
      ignore (git ~env p.root ("read-tree" :: (if before = zero then [ "--empty" ] else [ before ])));
      ignore (git ~env p.root ("update-index" :: "--add" :: "--remove" :: "--" :: mine));
      let tree = line ~env p.root [ "write-tree" ] in
      line ~env p.root ([ "commit-tree"; tree ] @ (if before = zero then [] else [ "-p"; before ]) @ [ "-m"; message ]))

let build a mine before = built a.p ~agent:a.agent ~message:(spec a) mine before

(* What a commit that may not reach the trunk leaves: nothing staged, and its files open in the card's scratch space. *)
let returned a mine before =
  ignore (run a.p.root (if before = zero then "rm" :: "-q" :: "--cached" :: "--ignore-unmatch" :: "--" :: mine else "reset" :: "-q" :: before :: "--" :: mine));
  let book = Ledger.read a.p a.card and now = Ledger.hashes a.p.root mine in
  let fresh = List.filter (fun f -> not (List.mem_assoc f book)) mine in
  List.iter (fun f -> if List.assoc f now <> None then Ledger.copy_in a.p a.card f) fresh;
  Ledger.keep a.p a.card (book @ List.map (fun f -> (f, { Ledger.base = List.assoc f now; put = None })) fresh);
  printf "p8: nothing is left staged in the shared folder. The files of the commit are open in your scratch space: %s\n" (Ledger.space a.p a.card)

let taken_back a new_ why = record a (Event_types.Taken_back { agent = a.agent; card = a.card; commit = short 7 new_; why }) (sprintf "the commit %s by %s on %s failed from a clean copy and was taken back" (short 7 new_) a.agent a.card)

let given_back a new_ before mine why said = taken_back a new_ why; returned a mine before; raise (Stop said)

let quoted f = if f <> "" && String.for_all (function 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '@' | '%' | '+' | '=' | ':' | ',' | '.' | '/' | '-' | '_' -> true | _ -> false) f then f
  else "'" ^ String.concat "'\"'\"'" (String.split_on_char '\'' f) ^ "'"

(* The file leases on these files go back, as the core decides every lease. *)
let release a back =
  let words = [ "release"; a.card; "--agent"; a.agent; "--why"; "committed"; "--project"; a.p.root; "--tool"; a.entry ] @ List.concat_map (fun f -> [ "--file"; f ]) back in
  match if back = [] then Ok None else Result.map Option.some (Asking.parse words) with
  | Ok None -> ()
  | Ok (Some (_, ask)) -> let rc = Asking.run a.p { ask with worked = a.worked } in if rc <> 0 then raise (Refused rc)
  | Error e -> raise (Stop ("p8b: " ^ e))

(* A commit ends the transaction of each file it took: closed, its copy out of the scratch space, its lease back. *)
let closed a mine =
  let book = Ledger.read a.p a.card in
  let now = Ledger.hashes (Ledger.space a.p a.card) (List.map fst book) in
  let shut = List.filter (fun f -> match List.assoc_opt f book with Some e -> List.assoc f now = e.base && e.base <> None | None -> false) mine in
  let gone = List.filter (fun f -> match List.assoc_opt f book with Some e -> List.assoc f now = e.base | None -> false) mine in
  let book = List.filter_map (fun (f, (e : Ledger.entry)) -> if List.mem f gone then None else Some (f, if List.mem f mine then { e with put = None } else e)) book in
  Ledger.clear a.p a.card shut;
  Ledger.keep a.p a.card book;
  release a (List.filter (fun f -> not (List.mem_assoc f book)) mine);
  if shut <> [] then printf "closed %d files. To go on with them: p8 open %s %s --agent %s\n" (List.length shut) a.card (String.concat " " (List.map quoted shut)) a.agent

(* Record the commit and only then move the trunk onto it, with the trunk held still. *)
let landed a new_ before mine waited =
  let s = line a.p.repo [ "rev-parse"; "--short"; new_ ] in
  record a (Event_types.Commit { agent = a.agent; card = a.card; commit = s; files = List.length mine; waited }) (sprintf "%s committed %s on %s" a.agent s a.card);
  (match run a.p.repo [ "update-ref"; "-m"; "p8 commit"; "HEAD"; new_; before ] with
   | Ok _ -> ()
   | Error _ -> given_back a new_ before mine "the trunk moved while it was verified"
                  (sprintf "p8: the trunk moved while %s was verified, so it was not moved onto it. Your files are as you left them. Commit again." (short 7 new_)));
  ignore (git a.p.root ("reset" :: "-q" :: new_ :: "--" :: mine));
  closed a mine;
  printf "committed %s: %d files\n" s (List.length mine)


(* The trunk moved while the commit was verified: the commit made again on the new tip, and whether to verify again. *)
let rebased a mine ~before ~new_ ~now ~said =
  (match Reusing.reused a.p.repo a.message with
   | [] -> ()
   | found -> given_back a new_ now mine "a clause id was introduced on the trunk while it was verified"
                (sprintf "%s\np8: that landed while %s was verified, so %s was not moved onto the trunk. Your files are as you left them. Change the message and commit again." (String.concat "\n" found) (short 7 new_) (short 7 new_)));
  let moved = build a mine now in
  match if a.verify then Meeting.met a.p ~prefix:a.prefix ~base:before ~mine:new_ ~trunk:now else [] with
  | _ :: _ as where ->
      printf "p8: the trunk moved while %s was verified, and what landed meets it (%s). Verifying it again on the new tip.\n%!" (short 7 new_) (String.concat "; " where);
      (moved, true)
  | [] ->
      if a.verify then
        record a (Event_types.Verified { agent = a.agent; card = Some a.card; commit = short 8 moved; tree = line a.p.repo [ "rev-parse"; moved ^ "^{tree}" ]; secs = 0.; mode = Some "surface";
                                         summary = sprintf "verified as %s on %s, and what landed meanwhile meets none of it: %s" (short 8 new_) (short 8 before) said })
          (sprintf "%s verified the work locally in 0.0s" a.agent);
      (moved, false)

let short_float f = if Float.is_integer f then sprintf "%.1f" f else sprintf "%g" f

(* Verify with no lock held, then hold the trunk still only to move it, verifying again when what landed meets it. *)
let rec landed_on a mine before new_ =
  let said =
    if not a.verify then ""
    else match Verifying.of_tool ~tool:a.tool ~root:a.p.root Surface.Commit new_ with
      | { Verifying.failure = Some f; detail; _ } ->
          taken_back a new_ f; print_endline detail; print_endline f;
          printf "p8: the commit %s was taken back before it reached the trunk. Your files are as you left them. Fix them and commit again.\n" (short 7 new_);
          returned a mine before; raise (Refused 5)
      | { Verifying.summary; secs; _ } ->
          record a (Event_types.Verified { agent = a.agent; card = Some a.card; commit = short 8 new_; tree = line a.p.repo [ "rev-parse"; new_ ^ "^{tree}" ]; secs; mode = Some "surface"; summary })
            (sprintf "%s verified the work locally in %ss" a.agent (short_float secs));
          summary in
  let t0 = Unix.gettimeofday () in
  let again = Landing.holding ~say:("commit", sprintf "%s on the card %s" a.agent a.card) a.p "commit.lock" (fun () ->
      let waited = Float.round ((Unix.gettimeofday () -. t0) *. 1000.) /. 1000. and now = head a in
      let moved, again = if now <> before then rebased a mine ~before ~new_ ~now ~said else (new_, false) in
      if again then Some (now, moved) else (landed a moved now mine waited; None)) in
  Option.iter (fun (now, moved) -> landed_on a mine now moved) again

let held a =
  match Board.read_card a.p.repo ~project:a.p.schematic.name a.card with
  | Error e -> raise (Stop ("p8: " ^ e))
  | Ok (Some (_, c)) when c.owner = Some a.agent && c.status = Card_types.Done ->
      raise (Stop (sprintf "p8: the card %s is done, closed by %s, and a done card stays done. Cut a follow-up and claim that: p8 cut <new-card> --module %s --title \"...\" --surface %s --agent %s"
                     a.card a.agent c.module_ (String.concat "," c.surface) a.agent))
  | Ok (Some (blob, c)) when c.owner = Some a.agent -> (blob, c)
  | Ok _ -> raise (Stop (sprintf "p8: %s does not hold card %s" a.agent a.card))

let commit a =
  let _, card = held a in
  (match Reusing.reused a.p.repo a.message with
   | [] -> ()
   | found -> raise (Stop (String.concat "\n" found ^ "\np8: nothing was committed, because a clause id is never reused. Your files are as you left them. Change the message and commit again.")));
  let a = { a with message = Reusing.in_order a.message } in
  let mine = taken a card in
  let before = head a in
  let new_ = build a mine before in
  ignore (Beat.start a.p { Beat.agent = a.agent; card = a.card } ~doing:"verifying a commit");
  landed_on a mine before new_

let rec parse a = function
  | [] -> Ok a
  | "--project" :: d :: rest -> parse (`Dir d :: a) rest
  | ("--agent" | "-m" | "--clauses" | "--tool" | "--entry" | "--worked" as k) :: v :: rest -> parse (`Opt (k, v) :: a) rest
  | ("--no-verify" | "--leave-unowned" | "--no-cheap" as k) :: rest -> parse (`Flag k :: a) rest
  | w :: rest when not (String.starts_with ~prefix:"-" w) -> parse (`Card w :: a) rest
  | w :: _ -> Error ("unknown or incomplete option " ^ w)

let ask_of words =
  let ( let* ) = Result.bind in
  let* got = parse [] words in
  let opt k = List.find_map (function `Opt (k', v) when k' = k -> Some v | _ -> None) got in
  let flag k = List.mem (`Flag k) got in
  let* p = Project.load (Option.value (List.find_map (function `Dir d -> Some d | _ -> None) got) ~default:".") in
  let* card = Option.to_result ~none:"say which card: p8b commit|done <card> --agent A" (List.find_map (function `Card c -> Some c | _ -> None) got) in
  let* agent = Option.to_result ~none:"say who commits: --agent <name>" (opt "--agent") in
  let message = Option.value (opt "-m") ~default:"" in
  let* worked = Asking.worked (Option.value (opt "--worked") ~default:"") in
  let rel = if p.root = p.repo then "" else String.sub p.root (String.length p.repo + 1) (String.length p.root - String.length p.repo - 1) ^ "/" in
  Ok { p; prefix = rel; card; agent; message; clauses = Option.value (opt "--clauses") ~default:""; verify = not (flag "--no-verify"); cheap = not (flag "--no-cheap");
       leave = flag "--leave-unowned"; tool = Option.value (opt "--tool") ~default:p.repo; entry = Option.value (opt "--entry") ~default:(Filename.concat p.repo "p8"); worked }

let main words =
  match ask_of words with
  | Error e -> prerr_endline ("p8b: " ^ e); 2
  | Ok a when a.message = "" -> prerr_endline "p8b: say what the commit does: -m MESSAGE"; 2
  | Ok a -> (try commit a; 0 with Stop said -> prerr_endline said; 1 | Refused rc -> flush stdout; rc)
