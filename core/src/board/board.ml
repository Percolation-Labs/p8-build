type message = { kind : string; agent : string option; card : string option; fields : (string * Jx.t) list; say : string }

let card_path ~project card = Printf.sprintf "%s/cards/%s.json" project card

let record ?files:(_ : (string * string) list option) ?guard:(_ : (string option -> bool) option) (_ : string)
    ~project:(_ : string) (_ : message) : (bool, string) result =
  Error "Board.record: not built yet"

let read_card (_ : string) ~project:(_ : string) (_ : string) : (string * Jx.t) option = None

let write_card (_ : string) ~project:(_ : string) ~card:(_ : string) ~blob:(_ : string option) (_ : Jx.t)
    (_ : message) : (bool, string) result =
  Error "Board.write_card: not built yet"

let flashes (_ : string) ~project:(_ : string) : Jx.t list = []

let sync (_ : string) : (string list, string) result = Error "Board.sync: not built yet"
