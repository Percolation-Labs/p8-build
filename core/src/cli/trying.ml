open Resolving

let lexists f = match Unix.lstat f with _ -> true | exception Unix.Unix_error _ -> false

(* Make one file of the view what its source is: a copy, a link as a link, or absent when the source is. *)
let lay src dst =
  if lexists dst then Unix.unlink dst;
  if lexists src then begin
    Proc.mkdir_p (Filename.dirname dst);
    match (Unix.lstat src).st_kind with
    | Unix.S_LNK -> Unix.symlink (Unix.readlink src) dst
    | _ -> Proc.write_file dst (Proc.read_file src); Unix.chmod dst (Unix.stat src).st_perm
  end

(* A spare checkout of the last commit, with the shared folder's uncommitted finished files laid over it and the card's copies over those. *)
let view (a : Taking.ask) =
  let work = Filename.concat a.p.git_dir ("p8/view/" ^ a.card) and head = line a.p.repo [ "rev-parse"; "HEAD" ] in
  if Sys.file_exists (Filename.concat work ".git") then (ignore (git work [ "checkout"; "-q"; "-f"; "--detach"; head ]); ignore (git work [ "clean"; "-q"; "-f"; "-d" ]))
  else (ignore (run a.p.repo [ "worktree"; "prune" ]); ignore (git a.p.repo [ "worktree"; "add"; "-q"; "--detach"; work; head ]));
  let root = if a.prefix = "" then work else Filename.concat work (String.sub a.prefix 0 (String.length a.prefix - 1)) in
  let home = Ledger.space a.p a.card in
  List.iter (fun f -> lay (Filename.concat a.p.root f) (Filename.concat root f)) (Opening.changed a);
  List.iter (fun (f, (e : Ledger.entry)) -> if e.base <> None || lexists (Filename.concat home f) then lay (Filename.concat home f) (Filename.concat root f)) (Ledger.read a.p a.card);
  (work, root)

(* Run the command in the view, the view's own p8 first on the path where the project holds the tool; it ends as the command ends. *)
let tried (t : Opening.t) =
  let a = t.a in
  ignore (Committing.held a);
  let top, root = Landing.holding ~shared:true a.p "landing.lock" (fun () -> view a) in
  if t.command = [] then (print_endline root; 0)
  else begin
    let own = Sys.file_exists (Filename.concat top "tools/p8.py") && (try Unix.access (Filename.concat top "p8") [ Unix.X_OK ]; true with Unix.Unix_error _ -> false) in
    let env = Array.to_list (Unix.environment ()) |> List.filter (fun v -> not (List.exists (fun k -> String.starts_with ~prefix:k v) [ "P8_NO_RECORD="; "P8_OFFLINE=" ])) in
    let env = List.map (fun v -> if own && String.starts_with ~prefix:"PATH=" v then "PATH=" ^ top ^ ":" ^ String.sub v 5 (String.length v - 5) else v) env in
    flush stdout;
    Unix.chdir root;
    let pid = Unix.create_process_env "/bin/sh" (Array.of_list ([ "/bin/sh"; "-c"; "exec \"$@\""; "sh" ] @ t.command)) (Array.of_list ("P8_NO_RECORD=1" :: "P8_OFFLINE=1" :: env)) Unix.stdin Unix.stdout Unix.stderr in
    match snd (Unix.waitpid [] pid) with Unix.WEXITED rc -> rc | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> 1
  end

let main words = match Opening.parse words with Error e -> prerr_endline ("p8b: " ^ e); 2 | Ok t -> (try tried t with Stop said -> flush stdout; prerr_endline said; 1)
