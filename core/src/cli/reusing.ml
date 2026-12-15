open Resolving

let after prefix l = if String.starts_with ~prefix l then Some (String.sub l (String.length prefix) (String.length l - String.length prefix)) else None
let rec cut s i = if i + 1 >= String.length s then s else if s.[i] = ':' && s.[i + 1] = ' ' then String.sub s 0 i else cut s (i + 1)
let id_of rest = String.trim (cut rest 0)

let lines_of message =
  let ls = String.split_on_char '\n' message in
  (List.filter_map (fun l -> Option.map id_of (after "Clause: " l)) ls, List.filter_map (fun l -> Option.map String.trim (after "Supersedes: " l)) ls)

let in_order message =
  let made, retired = lines_of message in
  let both = List.filter (fun id -> List.mem id retired) made in
  let one l =
    let id = Option.map id_of (after "Clause: " l) and old = Option.map String.trim (after "Supersedes: " l) in
    (match id with Some id when List.mem id both -> [ "Supersedes: " ^ id ] | _ -> [])
    @ match old with Some o when List.mem o both -> [] | _ -> [ l ]
  in
  String.concat "\n" (List.concat_map one (String.split_on_char '\n' message))

let number id = match String.rindex_opt id '-' with
  | Some i -> let n = String.sub id (i + 1) (String.length id - i - 1) in if n <> "" && String.for_all (fun c -> c >= '0' && c <= '9') n then int_of_string_opt n else None
  | None -> None

let next_free id taken =
  let prefix = Clause.prefix id in
  let mine = List.filter_map (fun t -> if String.contains t '-' && Clause.prefix t = prefix then number t else None) taken in
  sprintf "%s-%d" prefix (1 + List.fold_left max 0 mine)

(* The blocks of a log, each ended by a line ==END==. *)
let split_end s =
  let mark = "==END==\n" in
  let n = String.length mark in
  let rec go start i acc =
    if i + n > String.length s then List.rev (String.sub s start (String.length s - start) :: acc)
    else if String.sub s i n = mark then go (i + n) (i + n) (String.sub s start (i - start) :: acc)
    else go start (i + 1) acc
  in
  go 0 0 []

(* Every clause the trunk and origin's trunk ever introduced, live or retired, by id. *)
let spent top =
  let log = git top [ "log"; "--reverse"; "--format=%H%n%B%n==END=="; "--ignore-missing"; "refs/remotes/origin/main"; "HEAD"; "--" ] in
  let one block = match String.index_opt block '\n' with Some i -> Some (String.trim (String.sub block 0 i), String.sub block i (String.length block - i)) | None -> None in
  let s = Clause.of_commits (List.filter_map (fun b -> one (String.trim b)) (split_end log)) in
  List.map (fun (c : Clause.t) -> (c.id, c)) (s.live @ s.dead)

let reused top message =
  let made, retired = lines_of message in
  if made = [] then []
  else
    let before = spent top in
    let taken = ref (List.map fst before @ made) in
    List.concat (List.mapi (fun n id ->
        let twice = List.mem id (List.filteri (fun i _ -> i < n) made) in
        match List.assoc_opt id before with
        | (None | Some _) when not twice && (not (List.mem_assoc id before) || List.mem id retired) -> []
        | found ->
            let free = next_free id !taken in
            taken := free :: !taken;
            match found with
            | Some c when not twice -> [ sprintf "%s: the commit %s already introduced it: %s\n    The next free id is %s. If this text replaces that one, add the line: Supersedes: %s" id c.commit c.text free id ]
            | _ -> [ sprintf "%s: this message introduces it twice. The next free id is %s." id free ]) made)
