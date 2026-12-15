let ( let* ) = Result.bind

type arrival = { path : string; blob : string option; mode : int }

let beside_new = ".p8-new" and beside_old = ".p8-old"
let lexists f = match Unix.lstat f with _ -> true | exception Unix.Unix_error _ -> false

let holding ?(shared = false) ?say (p : Project.t) name f =
  let file = Filename.concat (Filename.concat p.git_dir "p8") name in
  Proc.mkdir_p (Filename.dirname file);
  let fd = Unix.openfile file [ Unix.O_RDWR; Unix.O_CREAT; Unix.O_CLOEXEC ] 0o644 in
  let wait () = Unix.lockf fd (if shared then Unix.F_RLOCK else Unix.F_LOCK) 0 in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
      Option.iter (fun (what, who) ->
          (try Unix.lockf fd Unix.F_TLOCK 0 with Unix.Unix_error ((Unix.EAGAIN | Unix.EACCES), _, _) ->
             Printf.printf "p8: waiting for %s. A commit is verified before anything else moves the trunk. Then this %s goes on by itself.\n%!"
               (match Proc.read_file file with "" -> "the command that moves the trunk now" | s -> s) what; wait ());
          Unix.ftruncate fd 0;
          ignore (Unix.single_write_substring fd (Printf.sprintf "the %s of %s" what who) 0 (String.length what + String.length who + 8))) say;
      if say = None then wait ();
      f ())

(* Git never reports the files a landing writes beside their places. *)
let unseen (p : Project.t) =
  let* path = Git.read p.root [ "rev-parse"; "--git-path"; "info/exclude" ] in
  let path = String.trim path in
  let path = if Filename.is_relative path then Filename.concat p.root path else path in
  let had = if Sys.file_exists path then Proc.read_file path else "" in
  let mark = "*" ^ beside_new in
  let rec has i = i + String.length mark <= String.length had && (String.sub had i (String.length mark) = mark || has (i + 1)) in
  if not (has 0) then (Proc.mkdir_p (Filename.dirname path); Proc.write_file path (had ^ Printf.sprintf "*%s\n*%s\n" beside_new beside_old));
  Ok ()

let beside p root a =
  let full = Filename.concat root a.path in
  Proc.mkdir_p (Filename.dirname full);
  if lexists (full ^ beside_new) then Unix.unlink (full ^ beside_new);
  match a.blob with
  | None -> ()
  | Some blob -> (
      match Git.read p [ "cat-file"; "blob"; blob ] with
      | Error e -> failwith e
      | Ok data when a.mode = 0o120000 -> Unix.symlink data (full ^ beside_new)
      | Ok data -> Proc.write_file (full ^ beside_new) data; Unix.chmod (full ^ beside_new) a.mode)

let swap root a =
  let full = Filename.concat root a.path in
  if lexists full && a.blob = None then Unix.rename full (full ^ beside_old)
  else if lexists full then Unix.link ~follow:false full (full ^ beside_old);
  if a.blob <> None then Unix.rename (full ^ beside_new) full

let undo root done_ =
  List.iter (fun a -> let full = Filename.concat root a.path in
    if lexists (full ^ beside_old) then Unix.rename (full ^ beside_old) full else if lexists full then Unix.unlink full) done_

let why = function
  | Unix.Unix_error (e, _, arg) -> Unix.error_message e ^ (if arg = "" then "" else ": " ^ arg)
  | Failure e | Sys_error e -> e
  | e -> Printexc.to_string e

let land_all (p : Project.t) arrivals =
  let* () = unseen p in
  let done_ = ref [] in
  let tidy () = List.iter (fun a -> List.iter (fun s -> let f = Filename.concat p.root a.path ^ s in if lexists f then Unix.unlink f) [ beside_new; beside_old ]) arrivals in
  Fun.protect ~finally:tidy (fun () ->
    try List.iter (beside p.root p.root) arrivals; List.iter (fun a -> swap p.root a; done_ := a :: !done_) arrivals; Ok ()
    with e ->
      (* a file whose own swap failed is back from beside it, if it got that far; one that was swapped is undone whole *)
      List.iter (fun a -> let f = Filename.concat p.root a.path in if lexists (f ^ beside_old) && not (List.memq a !done_) then Unix.rename (f ^ beside_old) f) arrivals;
      undo p.root !done_; Error ("p8: nothing was put. The shared folder is as it was: " ^ why e))

let arrival line =
  match String.split_on_char '\t' line with
  | [ path; blob; mode ] -> Some { path; blob = (if blob = "-" then None else Some blob); mode = int_of_string ("0o" ^ mode) }
  | _ -> None

let main words =
  let held = List.mem "--held" words in
  let rec dir = function "--project" :: d :: _ -> d | _ :: rest -> dir rest | [] -> "." in
  let dir = dir words in
  let arrivals = List.filter_map arrival (String.split_on_char '\n' (In_channel.input_all stdin)) in
  match Project.load dir with
  | Error e -> prerr_endline ("p8b: " ^ e); 2
  | Ok p -> (
      match if held then land_all p arrivals else holding p "landing.lock" (fun () -> land_all p arrivals) with
      | Ok () -> 0
      | Error e -> prerr_endline e; 1)
