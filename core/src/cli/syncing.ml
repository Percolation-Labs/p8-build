let usage =
  ("sync", "sync [--tool P8PY] [--fetched]: fetch origin's board, replay on it what only this clone has and push, printing each event dropped on the way; --fetched when this command fetched origin already")

let rec parse (dir, tool, fetched) = function
  | [] -> Ok (dir, tool, fetched)
  | "--project" :: dir :: rest -> parse (dir, tool, fetched) rest
  | "--tool" :: tool :: rest -> parse (dir, Some tool, fetched) rest
  | "--fetched" :: rest -> parse (dir, tool, true) rest
  | word :: _ -> Error ("unknown or incomplete option " ^ word)

let main words =
  match Result.bind (parse (".", None, false) words) (fun (dir, tool, fetched) -> Result.map (fun p -> (p, tool, fetched)) (Project.load dir)) with
  | Error e -> prerr_endline ("p8b: " ^ e); 2
  | Ok ((p : Project.t), tool, fetched) -> (
      if fetched then Board_reach.seen p.repo;
      match Board.sync ?tool p.repo with
      | Ok dropped -> List.iter print_endline dropped; 0
      | Error e -> prerr_endline ("p8b: " ^ e); 1)
