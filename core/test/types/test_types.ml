(* The global types against what the board holds: a card and an event as Python writes them are read into types and
   written back byte for byte, and a shape that breaks the type is refused with the field named. *)
open P8core
open Support

let card_text =
  {|{
 "accept": "a person can do it",
 "handed_back": {
  "by": "Mona",
  "held_by": "Joss",
  "note": null,
  "of": 6,
  "silent_minutes": 312.5,
  "step": 3,
  "why": "its lease ran out"
 },
 "id": "c",
 "module": "board",
 "owner": null,
 "status": "open",
 "surface": [
  "board",
  "git"
 ],
 "title": "a card"
}|}

let read_card text = Result.bind (Jx.parse text) Card_types.card_of_json
let read_event text = Result.bind (Jx.parse text) Event_types.event_of_json
let error_has sub = function Error e -> has sub e | Ok _ -> false
let event_line = {|{"agent": "Kai", "card": "c", "kind": "claim", "project": "p8-build", "t": 1797166247.053}|}

let () =
  let card = read_card card_text in
  check "TYP-1 a card as Python writes it is read into the type and written back byte for byte"
    (Result.map (fun c -> Board_json.pretty (Card_types.card_to_json c)) card = Ok card_text);
  check "TYP-1 the card's choices are types: its status is a variant and its owner an option"
    (match card with Ok { status = Card_types.Open; owner = None; handed_back = Some { step = Some 3; _ }; _ } -> true | _ -> false);
  check "TYP-6 a card with a field the type does not have is read, the field passed over, so adding a field never breaks a released reader"
    (Result.is_ok (read_card {|{"id": "c", "module": "m", "title": "t", "owner": null, "status": "open", "surface": [], "colour": "red"}|}));
  check "TYP-6 a card with no surface is refused, the field named"
    (error_has "Card: the field surface is missing" (read_card {|{"id": "c", "module": "m", "title": "t", "owner": null, "status": "open"}|}));
  check "TYP-6 a status the type does not name is refused"
    (error_has "expected one of open" (read_card {|{"id": "c", "module": "m", "title": "t", "owner": null, "status": "late", "surface": []}|}));
  check "TYP-3 an event is read into its case by its kind and written back byte for byte"
    (Result.map (fun e -> Board_json.line (Event_types.event_to_json e)) (read_event event_line) = Ok event_line);
  check "TYP-3 an event's kind is a case that carries its own fields"
    (match read_event event_line with Ok { body = Event_types.Claim { agent = "Kai"; card = "c" }; _ } -> true | _ -> false);
  check "TYP-3 an event of a kind the type does not name is refused, the kind named"
    (error_has "no case Toby" (read_event {|{"agent": "Toby", "kind": "Toby here", "project": "p", "t": 1.0}|}));
  check "TYP-3 a whole number of minutes is written as a float on every side"
    (Result.map (fun e -> Board_json.line (Event_types.event_to_json e))
       (read_event {|{"agent": "a", "by": "a", "card": "c", "held_by": "b", "kind": "handed_back", "note": null, "of": null, "project": "p", "silent_minutes": 3, "step": null, "t": 1.0, "why": "w"}|})
    |> Result.fold ~ok:(has {|"silent_minutes": 3.0|}) ~error:(fun _ -> false));
  finish ()
