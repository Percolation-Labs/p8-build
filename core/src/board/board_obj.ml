let ( let* ) = Result.bind
let ident (who : string) (now : float) : string = Printf.sprintf "%s <%s@p8.local> %d +0000" who who (int_of_float now)

let rec tree (dir : string) ~(base : string option) (edits : Board_tree.edit list) : (string, string) result =
  let* held = Board_git.read_tree dir base in
  let level = Board_tree.level held edits in
  let written acc (f : Board_tree.folder) =
    let* done_ = acc in
    let* hash = tree dir ~base:f.was f.edits in
    Ok ({ Board_tree.name = f.name; kind = Board_tree.Tree; hash } :: done_)
  in
  let* folders = List.fold_left written (Ok []) level.folders in
  Board_git.write_tree dir (level.entries @ List.rev folders)

let commit (dir : string) ~(parent : string option) ~(edits : Board_tree.edit list) ~(ident : string) (message : string) :
    (string, string) result =
  let* base = match parent with None -> Ok None | Some p -> Result.map Option.some (Board_git.tree_of dir p) in
  let* tree = tree dir ~base edits in
  Board_git.write_commit dir { tree; parent; ident; message }
