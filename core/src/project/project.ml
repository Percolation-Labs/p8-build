type t = { root : string; repo : string; git_dir : string; schematic : Schematic.t; config : Schematic.config }

let ( let* ) = Result.bind

let load dir =
  let dir = try Unix.realpath dir with Unix.Unix_error _ -> dir in
  let* root = Option.to_result ~none:("no .p8/schematic.json at or above " ^ dir) (Schematic.find_root dir) in
  let* schematic, config = Schematic.load root in
  let not_git _ = root ^ " is not inside a git repository" in
  let* repo = Result.map_error not_git (Git.toplevel root) in
  let* git_dir = Result.map_error not_git (Git.git_dir root) in
  Ok { root; repo; git_dir; schematic; config }
