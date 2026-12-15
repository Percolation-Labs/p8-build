open Resolving

(* Every card's commits on the trunk, oldest first, with their full and short hashes. *)
let landed (p : Project.t) =
  let said = git p.root [ "log"; "--reverse"; "--format=%H %h %(trailers:key=Card,valueonly,separator=%x2C)"; "HEAD"; "--"; "." ] in
  List.filter_map (fun l -> match String.split_on_char ' ' l with c :: s :: card when String.trim (String.concat " " card) <> "" -> Some (String.trim (String.concat " " card), (c, s)) | _ -> None) (lines said)

let mine p cid = List.filter_map (fun (k, c) -> if k = cid then Some c else None) (landed p)

let named (events : Git.event list) kind cid =
  List.filter_map (fun (e : Git.event) -> if e.kind = kind && Jx.str_opt e.json "card" = Some cid then Option.bind (Jx.str_opt e.json "commit") (fun c -> if c = "" then None else Some c) else None) events

(* The patch id of each commit Git holds: what its change does, which a replay keeps under a new hash. *)
let patch_ids top commits =
  let diffs = Result.value (run ~stdin:(String.concat "\n" commits ^ "\n") top [ "log"; "--no-walk"; "--ignore-missing"; "--stdin"; "-p"; "--format=commit %H" ]) ~default:"" in
  let pairs = lines (Result.value (run ~stdin:diffs top [ "patch-id"; "--stable" ]) ~default:"") in
  List.filter_map (fun l -> match String.split_on_char ' ' l with [ pid; c ] -> Some (c, pid) | _ -> None) pairs

(* Where on the trunk each named commit stands: at its own hash, or, once replayed, at the commit that makes its change again. *)
let placed top order at asked ~since =
  let direct c = List.find_map (fun h -> if String.starts_with ~prefix:c h then Hashtbl.find_opt at h else None) (List.filter (fun h -> String.length c >= 7 && String.sub h 0 7 = String.sub c 0 7) order) in
  let found = List.map (fun c -> (c, direct c)) (List.fold_left (fun seen c -> if List.mem c seen then seen else seen @ [ c ]) [] asked) in
  let lost = List.filter_map (fun (c, w) -> if w = None then Some c else None) found in
  let spare = List.filteri (fun i _ -> i >= since) order in
  if lost = [] || spare = [] then found
  else
    let ids = patch_ids top (lost @ spare) in
    let free = Hashtbl.create 97 in
    List.iter (fun h -> Option.iter (fun pid -> Hashtbl.replace free pid (Option.value (Hashtbl.find_opt free pid) ~default:[] @ [ h ])) (List.assoc_opt h ids)) spare;
    let taken = Hashtbl.create 17 in
    let again c =
      match List.find_opt (fun (k, _) -> String.starts_with ~prefix:c k && not (Hashtbl.mem at k)) ids with
      | None -> None
      | Some (full, pid) when not (Hashtbl.mem taken full) ->
          let w = match Hashtbl.find_opt free pid with Some (h :: rest) -> Hashtbl.replace free pid rest; Hashtbl.find_opt at h | _ -> None in
          Hashtbl.replace taken full w; w
      | Some (full, _) -> Hashtbl.find taken full in
    List.map (fun (c, w) -> (c, if w = None then again c else w)) found

let refuse_unverified (p : Project.t) cid agent events =
  match List.rev (mine p cid) with
  | [] -> ()
  | (last, short) :: _ ->
      let order = lines (git p.repo [ "log"; "--reverse"; "--format=%H"; "HEAD" ]) in
      let index = Hashtbl.create 997 in
      List.iteri (fun i h -> Hashtbl.replace index h i) order;
      let at h = Option.value (Hashtbl.find_opt index h) ~default:(-1) in
      let commits = named events Git.Commit cid and checks = named events Git.Verified cid in
      let where found c = Option.value (Option.join (List.assoc_opt c found)) ~default:(-1) in
      let first = placed p.repo order index (commits @ checks) ~since:(List.length order) in
      let answered = List.map (where first) commits and checked = List.fold_left max (-1) (List.map (where first) checks) in
      let open_ = List.filter (fun (c, _) -> not (List.mem (at c) answered) && at c > checked) (mine p cid) in
      let found = if open_ = [] then first else placed p.repo order index (commits @ checks) ~since:(List.fold_left min max_int (List.map (fun (c, _) -> at c) open_)) in
      if List.fold_left max (-1) (List.map (where found) checks) < at last then
        raise (Stop (sprintf "p8: the record holds no verification of %s, the last commit of the card %s on the trunk, so the card would close on work nobody verified. Verify it: p8 verify --agent %s, then p8 done again. The card stays open." short cid agent))
