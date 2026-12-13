(* The one decision on who holds a module, on the board as it stood on 13 Dec 2026. *)
open P8core
open Support

let joss_card = "one-count-of-the-founding-cards"
let mona_card = "a-clause-names-its-test"

(* A card as the board holds it, by its file on p8-board. *)
let card ~id ~owner ~surface =
  Printf.sprintf {|{"accept": "a person is told", "id": %S, "module": %S, "owner": %S, "status": "doing", "surface": [%s], "title": "t"}|}
    id (List.hd surface) owner (String.concat ", " (List.map (Printf.sprintf "%S") surface))
  |> Jx.parse |> Result.get_ok |> Card_types.card_of_json |> Result.get_ok

let board = [ card ~id:joss_card ~owner:"Joss" ~surface:[ "ci"; "tool"; "tool-stories" ];
              card ~id:mona_card ~owner:"Mona" ~surface:[ "tool-stories-lister" ] ]

(* An event as a board commit carries it in its body. *)
let event fields t = Result.get_ok (Git.parse_event (Printf.sprintf {|{%s, "project": "p8-build", "t": %.3f}|} fields t))

let quiet = 1797141000.
let now = quiet +. (5. *. 3600.)

(* Joss claimed, committed, was verified, then fell silent; Mona asked for tool-stories in a loop. *)
let events =
  [ event {|"agent": "Joss", "card": "one-count-of-the-founding-cards", "kind": "claim"|} (quiet -. 3600.);
    event {|"agent": "Joss", "card": "one-count-of-the-founding-cards", "commit": "6158722", "kind": "commit"|} (quiet -. 60.);
    event {|"agent": "Joss", "card": "one-count-of-the-founding-cards", "commit": "6158722", "kind": "verified"|} quiet;
    event {|"agent": "Mona", "card": "a-clause-names-its-test", "granted": false, "holder": "Joss", "kind": "extend", "module": "tool-stories", "other": "one-count-of-the-founding-cards"|} (now -. 10.);
    event {|"agent": "Rook", "card": "one-count-of-the-founding-cards", "kind": "note", "to": "Joss"|} (now -. 120.) ]

let seen = { Lease.events; flashes = []; worked = []; carried = [ joss_card ] }
let ask ?(seen = seen) ?(card = mona_card) modules = Lease.ask ~now ~term_minutes:25 seen ~holds:(Lease.holds board) ~card ~modules
let hold m = { Lease.module_ = m; card = joss_card; holder = "Joss" }

let () =
  check "LSE-3 Joss silent five hours on a committed, verified card: Mona's ask for tool-stories takes it over and closes the card"
    (ask [ "tool-stories" ] = Lease.Taken_over [ (hold "tool-stories", Lease.Closed) ]);
  let unverified = List.filter (fun (e : Git.event) -> e.kind <> Git.Verified) events in
  let back = Lease.Taken_over [ (hold "ci", Lease.Handed_back); (hold "tool", Lease.Handed_back) ] in
  check "LSE-3 a silent holder whose work no trunk commit carries, or no verified event names, is handed back open"
    (ask ~seen:{ seen with carried = [] } [ "ci"; "tool" ] = back && ask ~seen:{ seen with events = unverified } [ "ci"; "tool" ] = back);
  let flash = { Flash_types.agent = "Joss"; card = joss_card; step = 3; of_ = 6; note = "n"; t = 1797158940.0 } in
  check "LSE-4 a holder that flashed a minute ago is refused with the 24 minutes its lease has left, and nothing is taken"
    (ask ~seen:{ seen with flashes = [ flash ] } [ "tool"; "tool-stories" ] = Lease.Refused [ (hold "tool", Some 24.); (hold "tool-stories", Some 24.) ]);
  check "LSE-4 a holder never heard from on its card is refused with no minutes, because its lease has not started to run"
    (ask ~seen:{ seen with events = List.filter (fun (e : Git.event) -> e.agent <> Some "Joss") events } [ "ci" ] = Lease.Refused [ (hold "ci", None) ]);
  let step minutes ago =
    event (Printf.sprintf {|"agent": "Joss", "card": %S, "kind": "progress", "minutes": %d|} joss_card minutes) (now -. (ago *. 60.))
  in
  let declaring s = { seen with events = events @ [ s ] } in
  check "LSE-6 a holder that declared a 40-minute step 30 minutes ago is refused with the 10 left of it; one that declared 500 minutes two hours ago is held only to the cap and taken"
    (ask ~seen:(declaring (step 40 30.)) [ "ci" ] = Lease.Refused [ (hold "ci", Some 10.) ]
    && ask ~seen:(declaring (step 500 120.)) [ "ci" ] = Lease.Taken_over [ (hold "ci", Lease.Closed) ]);
  check "LSE-1 a card's own holds never stand in its way, and modules nobody holds are granted"
    (ask ~card:joss_card [ "ci"; "tool-stories"; "nobody-holds-this" ] = Lease.Granted);
  finish ()
