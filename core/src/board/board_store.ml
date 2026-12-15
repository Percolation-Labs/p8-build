let ( let* ) = Result.bind
let sprintf = Printf.sprintf

type where = { objects : string; hook : string; config : string; common : string }

(* Kept for the life of the process: where a repository keeps things does not move while one command runs. *)
let places : (string, where) Hashtbl.t = Hashtbl.create 4

let absolute (dir : string) (path : string) : string = if Filename.is_relative path then Filename.concat dir path else path

let where (dir : string) : (where, string) result =
  match (Hashtbl.find_opt places dir, Git.paths dir) with
  | Some w, _ -> Ok w
  | None, Some { objects; hook; config; common } -> Ok { objects; hook; config; common }
  | None, None -> (
      let args = [ "rev-parse"; "--git-path"; "objects"; "--git-path"; "hooks/pre-push"; "--git-path"; "config"; "--git-common-dir" ] in
      let* printed = Result.map_error Proc.failure_line (Proc.run "git" ("-C" :: dir :: args)) in
      match String.split_on_char '\n' (String.trim printed.Proc.out) with
      | [ objects; hook; config; common ] ->
          let w = { objects = absolute dir objects; hook = absolute dir hook; config = absolute dir config; common = absolute dir common } in
          Hashtbl.replace places dir w;
          Ok w
      | _ -> Error (sprintf "git %s in %s gave not four lines: %s" (String.concat " " args) dir (String.trim printed.Proc.out)))

(* The one reader of a folder, and the process that started it: a child made by fork never writes to its parent's. *)
type reader = { owner : int; pid : int; ask : out_channel; answer : in_channel }

let readers : (string, reader) Hashtbl.t = Hashtbl.create 4

let close_quietly (fds : Unix.file_descr list) : unit = List.iter (fun fd -> try Unix.close fd with Unix.Unix_error _ -> ()) fds

(* A reader that has died must not kill this process when it is written to: the write fails, and the reader is dropped. *)
let start (dir : string) : (reader, string) result =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let in_r, in_w = Unix.pipe ~cloexec:true () and out_r, out_w = Unix.pipe ~cloexec:true () in
  let null = Unix.openfile "/dev/null" [ Unix.O_WRONLY; Unix.O_CLOEXEC ] 0 in
  match Unix.create_process "git" [| "git"; "-C"; dir; "cat-file"; "--batch" |] in_r out_w null with
  | exception Unix.Unix_error (e, _, _) ->
      close_quietly [ in_r; in_w; out_r; out_w; null ];
      Error ("could not start git cat-file --batch in " ^ dir ^ ": " ^ Unix.error_message e)
  | pid ->
      close_quietly [ in_r; out_w; null ];
      let r = { owner = Unix.getpid (); pid; ask = Unix.out_channel_of_descr in_w; answer = Unix.in_channel_of_descr out_r } in
      Hashtbl.replace readers dir r;
      Ok r

let reader (dir : string) : (reader, string) result =
  match Hashtbl.find_opt readers dir with Some r when r.owner = Unix.getpid () -> Ok r | Some _ | None -> start dir

(* A reader whose answer could not be read is out of step for good: it is ended, and the next question starts another. *)
let drop (dir : string) (r : reader) : unit =
  Hashtbl.remove readers dir;
  close_out_noerr r.ask;
  close_in_noerr r.answer;
  (try Unix.kill r.pid Sys.sigkill with Unix.Unix_error _ -> ());
  ignore (try Unix.waitpid [] r.pid with Unix.Unix_error _ -> (0, Unix.WEXITED 0))

type obj = { hash : string; kind : Board_loose.kind; data : string }

(* "<hash> <kind> <size>\n<content>\n", or "<name> missing\n". *)
let answered (r : reader) (name : string) : (obj option, string) result =
  let header = input_line r.answer in
  if header = name ^ " missing" then Ok None
  else
    match String.split_on_char ' ' header with
    | [ hash; word; size ] when int_of_string_opt size <> None ->
        let* kind = Board_loose.kind_of_string word in
        let data = really_input_string r.answer (int_of_string size) in
        ignore (input_char r.answer);
        Ok (Some { hash; kind; data })
    | _ -> Error (sprintf "git cat-file --batch said %S of %s" header name)

let read (dir : string) (name : string) : (obj option, string) result =
  if String.contains name '\n' then Error (sprintf "no object is named with a new line: %S" name)
  else
    let* r = reader dir in
    let got = try output_string r.ask (name ^ "\n"); flush r.ask; answered r name with End_of_file | Sys_error _ -> Error "it ended" in
    match got with
    | Ok found -> Ok found
    | Error e -> drop dir r; Error (sprintf "git cat-file --batch in %s could not answer for %s: %s" dir name e)

(* At the top of a plain clone .git is the folder itself, and Git need not be started to say so. *)
let common (dir : string) : (string, string) result =
  let plain = Filename.concat dir ".git" in
  if Sys.file_exists (Filename.concat plain "HEAD") then Ok plain else Result.map (fun w -> w.common) (where dir)

let named_ref (dir : string) (ref : string) : (bool, string) result =
  let* common = common dir in
  let packed () =
    let lines = try String.split_on_char '\n' (Proc.read_file (Filename.concat common "packed-refs")) with Sys_error _ -> [] in
    List.exists (fun l -> String.length l > 41 && String.sub l 41 (String.length l - 41) = ref) lines
  in
  Ok (Sys.file_exists (Filename.concat common ref) || packed ())

let put_file (folder : string) (path : string) (bytes : string) : unit =
  Proc.mkdir_p folder;
  let tmp = Filename.temp_file ~temp_dir:folder "tmp_obj_" "" in
  let oc = open_out_bin tmp in
  Fun.protect ~finally:(fun () -> close_out_noerr oc) (fun () -> output_string oc bytes);
  Unix.chmod tmp 0o444;
  Sys.rename tmp path

let write (dir : string) (kind : Board_loose.kind) (content : string) : (string, string) result =
  let* w = where dir in
  let hash = Board_loose.name kind content in
  let folder = Filename.concat w.objects (String.sub hash 0 2) in
  let path = Filename.concat folder (String.sub hash 2 38) in
  if Sys.file_exists path then Ok hash
  else
    match put_file folder path (Board_loose.loose kind content) with
    | () -> Ok hash
    | exception Sys_error e -> Error (sprintf "could not write the object %s into %s: %s" hash w.objects e)
    | exception Unix.Unix_error (e, _, _) -> Error (sprintf "could not write the object %s into %s: %s" hash w.objects (Unix.error_message e))
