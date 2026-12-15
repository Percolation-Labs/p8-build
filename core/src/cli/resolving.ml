(* A follow stops with what it says, moving nothing. *)
exception Stop of string

let sprintf = Printf.sprintf

let has sub s =
  let n = String.length sub in
  let rec go i = i + n <= String.length s && (String.sub s i n = sub || go (i + 1)) in
  go 0

(* Git lets one process at a time write the index: one that finds it held by another agent's waits and tries again. *)
let run ?stdin ?(env = []) dir args =
  let prog, words = if env = [] then ("git", []) else ("env", env @ [ "git" ]) in
  let rec go tries =
    match Proc.run ?stdin prog (words @ [ "-C"; dir; "-c"; "core.quotePath=false" ] @ args) with
    | Ok o -> Ok o.out
    | Error f when tries > 1 && has "index.lock" f.printed.err -> Unix.sleepf 0.1; go (tries - 1)
    | Error f -> Error (sprintf "git %s failed in %s: %s" (String.concat " " args) dir (String.trim f.printed.err))
  in
  go 300

let git ?stdin ?env dir args = match run ?stdin ?env dir args with Ok out -> out | Error e -> raise (Stop ("p8: nothing was moved. " ^ e))
let line ?env dir args = String.trim (git ?env dir args)
let lines s = List.filter (( <> ) "") (String.split_on_char '\n' s)
let short n c = String.sub c 0 (min n (String.length c))

(* The author, mail and time a commit was written with, so a copy of it reads the same. *)
let identity top c =
  match String.split_on_char '|' (line top [ "log"; "-1"; "--format=%an|%ae|%at"; c ]) with
  | [ who; mail; at ] -> List.concat_map (fun r -> [ sprintf "GIT_%s_NAME=%s" r who; sprintf "GIT_%s_EMAIL=%s" r mail; sprintf "GIT_%s_DATE=%s +0000" r at ]) [ "AUTHOR"; "COMMITTER" ]
  | _ -> raise (Stop ("p8: git could not say who wrote " ^ c))

let message top c =
  let m = git top [ "log"; "-1"; "--format=%B"; c ] in
  let n = ref (String.length m) in
  while !n > 0 && m.[!n - 1] = '\n' do decr n done;
  String.sub m 0 !n

let commit_tree top ~tree ~parent c = line ~env:(identity top c) top [ "commit-tree"; tree; "-p"; parent; "-m"; message top c ]

type space = { commit : string; agent : string option; at : float; onto : string; paths : string list; done_ : string option }

let undecided = ".p8-undecided"
let place (p : Project.t) = Filename.concat p.git_dir "p8/resolve"
let folder p c = Filename.concat (place p) (short 12 c)
let inside ?(check = true) p s args = match run (folder p s.commit) args with Ok out -> out | Error _ when not check -> "" | Error e -> raise (Stop ("p8: nothing was moved. " ^ e))

let space_of p c =
  let f = folder p c ^ ".json" in
  if not (Sys.file_exists f) then None
  else
    match Jx.parse (Proc.read_file f) with
    | Error _ -> None
    | Ok j ->
        Some { commit = Jx.str j "commit"; agent = Jx.str_opt j "agent"; at = Option.value (Jx.float_opt j "at") ~default:0.;
               onto = Jx.str j "onto"; paths = Jx.strings j "paths"; done_ = Jx.str_opt j "done" }

let keep p s =
  Proc.mkdir_p (place p);
  let str = function Some v -> `String v | None -> `Null in
  let j = `Assoc [ ("commit", `String s.commit); ("agent", str s.agent); ("at", `Float s.at); ("onto", `String s.onto);
                   ("paths", `List (List.map (fun v -> `String v) s.paths)); ("done", str s.done_) ] in
  Proc.write_file (folder p s.commit ^ ".new") (Yojson.Safe.pretty_to_string j);
  Sys.rename (folder p s.commit ^ ".new") (folder p s.commit ^ ".json");
  s

(* Keep a commit under a local ref of its own, which no p8 removes, and answer the ref. *)
let kept (p : Project.t) c =
  let ref_ = "refs/p8/kept/" ^ short 12 c in
  ignore (git p.repo [ "update-ref"; ref_; c ]);
  ref_

(* The commit of what the checkout holds now, under the author, time and message of the commit resolved. *)
let made_of (p : Project.t) s =
  ignore (inside p s [ "add"; "-u" ]);
  let made = commit_tree p.repo ~tree:(String.trim (inside p s [ "write-tree" ])) ~parent:s.onto s.commit in
  ignore (inside p s [ "update-ref"; "--no-deref"; "HEAD"; made ]);
  made

let left p s =
  let marked = lines (inside ~check:false p s [ "grep"; "-lE"; "^(<{7}|>{7}) [0-9a-f]{40}" ]) in
  marked @ if Sys.file_exists (Filename.concat (folder p s.commit) undecided) then [ undecided ] else []

let lay (p : Project.t) s tree =
  if Sys.file_exists (Filename.concat (folder p s.commit) ".git") then ignore (inside p s [ "checkout"; "-q"; "-f"; "--detach"; s.onto ])
  else (ignore (git p.repo [ "worktree"; "prune" ]); ignore (git p.repo [ "worktree"; "add"; "-q"; "--detach"; folder p s.commit; s.onto ]));
  ignore (inside p s [ "read-tree"; "--reset"; "-u"; tree ]);
  let marked = left p s in
  (match List.filter (fun f -> not (List.mem f marked)) s.paths with
   | [] -> ()
   | silent ->
       Proc.write_file (Filename.concat (folder p s.commit) undecided)
         ("Git could put no conflict marks in these files. Leave each as it should be, or delete it, then delete this file:\n" ^ String.concat "\n" silent ^ "\n"));
  ignore (keep p s)

(* Stop the follow, and say where the disagreement is settled and the one command that goes on from there. *)
let how (p : Project.t) s files =
  Printf.printf "the commit is %s: %s\nit is laid out as it would land on the trunk in %s\nto resolve there: %s\none side is git show %s, the other git show %s:<path>. The edited files keep the commit's author and message. A new file is taken once you git add it there.\n"
    (short 8 s.commit) (line p.repo [ "log"; "-1"; "--format=%s"; s.commit ]) (folder p s.commit) (String.concat ", " files) (short 8 s.commit) (short 8 s.onto);
  raise (Stop (sprintf "p8: nothing was moved. The local commit %s and main on origin both changed %s. Two finished files disagree. Resolve them in %s, then: p8 follow --agent %s"
    (short 8 s.commit) (String.concat ", " s.paths) (folder p s.commit) (Option.value s.agent ~default:"<you>")))

(* The resolution of a commit that disagrees with the trunk, once its agent finished one; otherwise the follow ends. *)
let disputed p c ~onto ~tree paths ~agent ~now =
  let s =
    match space_of p c with
    | Some s when s.done_ = None -> s
    | before ->
        let s = { commit = c; agent = (match agent with Some _ -> agent | None -> Option.bind before (fun b -> b.agent)); at = now; onto; paths; done_ = None } in
        Option.iter (fun b -> Printf.printf "the commit is laid out anew, because the trunk moved again. What stood there is kept at %s.\n" (kept p (made_of p b))) before;
        lay p s tree;
        how p s (left p s)
  in
  (match left p s with [] -> () | todo -> how p s todo);
  Option.get (keep p { s with done_ = Some (made_of p s) }).done_

(* The form a commit is replayed in: its resolution when it has one, with what its agent changed there since. *)
let form_of p c ~agent =
  match space_of p c with
  | None | Some { done_ = None; _ } -> c
  | Some s when s.agent = agent && left p s = [] && String.trim (inside p s [ "diff"; "--name-only" ]) <> "" ->
      Option.get (keep p { s with done_ = Some (made_of p s) }).done_
  | Some s -> Option.get s.done_

(* Give up every space once main has followed; one still open is kept first, and that is said. *)
let cleared (p : Project.t) =
  let names = if Sys.file_exists (place p) then List.sort compare (Array.to_list (Sys.readdir (place p))) else [] in
  List.iter (fun name ->
      match if Filename.check_suffix name ".json" then space_of p (Filename.chop_suffix name ".json") else None with
      | None -> ()
      | Some s ->
          if s.done_ = None then
            Printf.printf "the resolution of %s by %s is not needed any more. What was done in it is kept at %s.\n" (short 8 s.commit)
              (Option.value s.agent ~default:"an agent") (kept p (made_of p s));
          ignore (run p.repo [ "worktree"; "remove"; "--force"; folder p s.commit ]);
          Sys.remove (folder p s.commit ^ ".json"))
    names
