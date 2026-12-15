let ( let* ) = Result.bind

let usage =
  ("status", "status [--json] [--worked CARD=SECONDS,...] | status --file [--at COMMIT] [--changed PATH=BLOB]...: the live state of the project, or the state.json of a board commit not made yet, its event on stdin")

type ask = { dir : string; json : bool; file : bool; at : string option; changed : (string * string) list; worked : (string * float) list }

let rec parse a = function
  | [] -> Ok a
  | "--project" :: dir :: rest -> parse { a with dir } rest
  | "--json" :: rest -> parse { a with json = true } rest
  | "--file" :: rest -> parse { a with file = true } rest
  | "--at" :: at :: rest -> parse { a with at = Some at } rest
  | "--worked" :: said :: rest -> let* worked = Asking.worked said in parse { a with worked } rest
  | "--changed" :: pair :: rest when String.contains pair '=' ->
      let cut = String.rindex pair '=' in
      parse { a with changed = a.changed @ [ (String.sub pair 0 cut, String.sub pair (cut + 1) (String.length pair - cut - 1)) ] } rest
  | word :: _ -> Error ("unknown or incomplete option " ^ word)

let answer a =
  let* p = Project.load a.dir in
  if a.file then
    let* m = Moment.read p ~at:a.at ~changed:a.changed ~event:(Some (In_channel.input_all stdin)) ~worked:a.worked in
    Result.map State.file (State.read m ~fresh:false)
  else
    let* at = Board_git.tip p.repo Board_git.board in
    let* m = Moment.read p ~at ~changed:[] ~event:None ~worked:a.worked in
    let* s = State.read m ~fresh:true in
    let undelivered = State.undelivered m in
    Ok (if a.json then Board_json.pretty (State.to_json s ~undelivered) ^ "\n" else String.concat "\n" (State.lines s ~undelivered) ^ "\n")

let main words =
  match Result.bind (parse { dir = "."; json = false; file = false; at = None; changed = []; worked = [] } words) answer with
  | Ok said -> print_string said; 0
  | Error e -> prerr_endline ("p8b: " ^ e); 2
