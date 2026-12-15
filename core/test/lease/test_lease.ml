(* The one decision on who holds what, on the board as it stood on 13 Dec 2026: Joss silent five hours on a card, Mona
   asking for one of its files in a loop. Since a-lease-holds-files a card holds the files it has open and the
   contracts it was cut with, not whole modules. *)
open P8core
open Support

let joss_card = "one-count-of-the-founding-cards"
let mona_card = "a-clause-names-its-test"
let ari_card = "ari-put-and-went"

let strings xs = String.concat ", " (List.map (Printf.sprintf "%S") xs)

(* A card as the board holds it, by its file on p8-board. *)
let card ?(status = "doing") ?(extra = "") ~id ~owner ~files ~contract () =
  Printf.sprintf
    {|{"accept": "a", "id": %S, "module": "tool", "owner": %s, "status": %S, "surface": ["tool"], "files": [%s], "contract": [%s], "title": "t"%s}|}
    id owner status (strings files) (strings contract) extra
  |> Jx.parse |> Result.get_ok |> Card_types.card_of_json |> Result.get_ok

let back = {|, "handed_back": {"held_by": "Ari", "by": "Rook", "why": "w", "silent_minutes": 30, "step": null, "of": null, "note": null}|}

let board =
  [ card ~id:joss_card ~owner:{|"Joss"|} ~files:[ "ci/run.sh"; "tools/p8.py" ] ~contract:[ "tool-stories" ] ();
    card ~id:mona_card ~owner:{|"Mona"|} ~files:[ "tools/p8lib/stories/lister.py" ] ~contract:[] ();
    card ~id:ari_card ~owner:"null" ~status:"open" ~extra:back ~files:[ "tools/p8lib/sync/__init__.py" ] ~contract:[] ();
    card ~id:"long-done" ~owner:{|"Ned"|} ~status:"done" ~files:[ "tools/p8.py" ] ~contract:[ "tool" ] () ]

(* An event as a board commit carries it in its body. *)
let event fields t = Result.get_ok (Git.parse_event (Printf.sprintf {|{%s, "project": "p8-build", "t": %.3f}|} fields t))

let quiet = 1797141000.
let now = quiet +. (5. *. 3600.)

(* Joss claimed, committed, was verified, then fell silent; Mona asked for one of its files in a loop. *)
let events =
  [ event {|"agent": "Joss", "card": "one-count-of-the-founding-cards", "kind": "claim"|} (quiet -. 3600.);
    event {|"agent": "Joss", "card": "one-count-of-the-founding-cards", "commit": "6158722", "kind": "commit"|} (quiet -. 60.);
    event {|"agent": "Joss", "card": "one-count-of-the-founding-cards", "commit": "6158722", "kind": "verified"|} quiet;
    event {|"agent": "Mona", "card": "one-count-of-the-founding-cards", "holder": "Joss", "kind": "occupied", "path": "tools/p8.py"|} (now -. 10.);
    event {|"agent": "Rook", "card": "one-count-of-the-founding-cards", "kind": "note", "to": "Joss"|} (now -. 120.) ]

let seen = { Lease.events; flashes = []; worked = []; carried = [ joss_card ] }
let ask ?(seen = seen) ?(card = mona_card) things = Lease.ask ~now ~term_minutes:25 seen ~holds:(Lease.holds board) ~card ~things
let joss thing = { Lease.thing; card = joss_card; holder = "Joss"; by = Lease.In_hand }
let f p = Lease.File p

let () =
  check "LSE-7 a card holds a file lease on each file it has open and a contract lease on each module it was cut with; a card handed back keeps its files, and no other card off hand holds anything"
    (List.map (fun (h : Lease.hold) -> (h.card, h.thing, h.by)) (Lease.holds board)
    = [ (mona_card, f "tools/p8lib/stories/lister.py", Lease.In_hand); (ari_card, f "tools/p8lib/sync/__init__.py", Lease.Kept);
        (joss_card, f "ci/run.sh", Lease.In_hand); (joss_card, f "tools/p8.py", Lease.In_hand); (joss_card, Lease.Contract "tool-stories", Lease.In_hand) ]);
  check "LSE-1 files and contracts nobody else holds are granted, so two cards work in one module on files apart; a card's own holds never stand in its way"
    (ask [ f "tools/p8lib/stories/other.py"; Lease.Contract "tool" ] = Lease.Granted
    && ask ~card:joss_card [ f "tools/p8.py"; Lease.Contract "tool-stories" ] = Lease.Granted);
  check "LSE-3 Joss silent five hours on a committed, verified card: Mona's open of tools/p8.py takes it over and closes the card"
    (ask [ f "tools/p8.py" ] = Lease.Taken_over [ (joss (f "tools/p8.py"), Lease.Closed) ]);
  let unverified = List.filter (fun (e : Git.event) -> e.kind <> Git.Verified) events in
  let back = Lease.Taken_over [ (joss (f "ci/run.sh"), Lease.Handed_back); (joss (Lease.Contract "tool-stories"), Lease.Handed_back) ] in
  check "LSE-3 a silent holder whose work no trunk commit carries, or no verified event names, is handed back open"
    (ask ~seen:{ seen with carried = [] } [ f "ci/run.sh"; Lease.Contract "tool-stories" ] = back
    && ask ~seen:{ seen with events = unverified } [ f "ci/run.sh"; Lease.Contract "tool-stories" ] = back);
  let flash = { Flash_types.agent = "Joss"; card = joss_card; step = 3; of_ = 6; note = "n"; doing = None; said = None; t = 1797158940.0 } in
  check "LSE-4 the second to open a file a working holder has open is refused with the 24 minutes its lease has left, and a contract change with the contract holder's, and nothing is taken"
    (ask ~seen:{ seen with flashes = [ flash ] } [ f "tools/p8.py"; Lease.Contract "tool-stories" ]
    = Lease.Refused [ (joss (f "tools/p8.py"), Some 24.); (joss (Lease.Contract "tool-stories"), Some 24.) ]);
  check "LSE-4 a holder never heard from on its card is refused with no minutes, because its lease has not started to run"
    (ask ~seen:{ seen with events = List.filter (fun (e : Git.event) -> e.agent <> Some "Joss") events } [ f "ci/run.sh" ]
    = Lease.Refused [ (joss (f "ci/run.sh"), None) ]);
  let step minutes ago =
    event (Printf.sprintf {|"agent": "Joss", "card": %S, "kind": "progress", "minutes": %d|} joss_card minutes) (now -. (ago *. 60.))
  in
  let declaring s = { seen with events = events @ [ s ] } in
  check "LSE-6 and LEASE-10 a holder that declared a 40-minute step 30 minutes ago is refused with the 10 left of it; one that declared 500 minutes two hours ago is held only to the cap and taken"
    (ask ~seen:(declaring (step 40 30.)) [ f "ci/run.sh" ] = Lease.Refused [ (joss (f "ci/run.sh"), Some 10.) ]
    && ask ~seen:(declaring (step 500 120.)) [ f "ci/run.sh" ] = Lease.Taken_over [ (joss (f "ci/run.sh"), Lease.Closed) ]);
  let kept = { Lease.thing = f "tools/p8lib/sync/__init__.py"; card = ari_card; holder = "Ari"; by = Lease.Kept } in
  check "LSE-8 a file a handed-back card kept, put and not committed, goes with what was put to the next card that opens it, and to nobody by silence alone"
    (ask [ f "tools/p8lib/sync/__init__.py" ] = Lease.Taken_over [ (kept, Lease.Carried) ]);
  finish ()
