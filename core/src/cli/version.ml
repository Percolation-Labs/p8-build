(* The tool that is installed: the nearest folder above the program with the Python tool in it, so the version of a
   project, or of anything else that keeps a file VERSION, is never taken for that of p8. *)
let rec home dir =
  if Sys.file_exists (Filename.concat (Filename.concat dir "tools") "p8.py") then Some dir
  else
    let parent = Filename.dirname dir in
    if parent = dir then None else home parent

let beside program =
  let program = try Unix.realpath program with Unix.Unix_error _ | Invalid_argument _ -> program in
  let read dir = try Some (String.trim (Proc.read_file (Filename.concat dir "VERSION"))) with Sys_error _ -> None in
  Option.bind (home (Filename.dirname program)) read

let line program =
  match beside program with Some v -> "p8b " ^ v | None -> "p8b of no known version: no file VERSION is beside it"
