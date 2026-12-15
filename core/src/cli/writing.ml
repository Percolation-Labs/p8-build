let ( let* ) = Result.bind

let usage =
  ("write", "write --author NAME [--file PATH=BLOB]... [--unchanged PATH=BLOB]... [--worked CARD=SECONDS,...]: the board commit whose message is on stdin, with the files it changes (PATH= takes one away) and the state.json it leaves, over a tip where each --unchanged file is still that blob (PATH= for none). Exit 1 when one is not. With --can, only whether this p8b writes the board")

type ask = { dir : string; author : string option; files : (string * string) list; unchanged : (string * string option) list; worked : (string * float) list }

let pair s =
  let cut = String.index s '=' in
  (String.sub s 0 cut, String.sub s (cut + 1) (String.length s - cut - 1))

let rec parse a = function
  | [] -> Ok a
  | "--project" :: dir :: rest -> parse { a with dir } rest
  | "--author" :: who :: rest -> parse { a with author = Some who } rest
  | "--worked" :: said :: rest -> let* worked = Asking.worked said in parse { a with worked } rest
  | "--file" :: p :: rest when String.contains p '=' -> parse { a with files = a.files @ [ pair p ] } rest
  | "--unchanged" :: p :: rest when String.contains p '=' ->
      let path, blob = pair p in
      parse { a with unchanged = a.unchanged @ [ (path, if blob = "" then None else Some blob) ] } rest
  | word :: _ -> Error ("unknown or incomplete option " ^ word)

(* The event is the last line of the message that begins an object, as every reader of the board takes it. *)
let event message = List.fold_left (fun found l -> if String.starts_with ~prefix:"{" l then l else found) "" (String.split_on_char '\n' message)

let answer a =
  let* p = Project.load a.dir in
  let* author = Option.to_result ~none:"say who writes the event: --author NAME" a.author in
  let message = In_channel.input_all stdin in
  let* now = Clock.now () in
  let edit (path, blob) = { Board_tree.path; change = (if blob = "" then Board_tree.Remove else Board_tree.Put blob) } in
  Board.given p.repo ~edits:(List.map edit a.files) ~unchanged:a.unchanged ~follow:[ State.follower ~worked:a.worked p ]
    ~ident:(Board_obj.ident author now) ~event:(event message) message

let main = function
  | words when List.mem "--can" words -> 0  (* asked only whether this p8b writes the board: it does *)
  | words -> (
  match Result.bind (parse { dir = "."; author = None; files = []; unchanged = []; worked = [] } words) answer with
  | Ok true -> 0
  | Ok false -> prerr_endline "p8b: a file the event was made from changed on the board meanwhile, so it was not written"; 1
  | Error e -> prerr_endline ("p8b: " ^ e); 2)
