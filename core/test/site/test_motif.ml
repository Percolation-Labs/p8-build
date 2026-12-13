(* The motifs replayed from the board's record, and the edges played from the schematic. *)
open P8core
open Support

let ev body = Result.get_ok (Git.parse_event body)
let card body = Result.get_ok (Jx.parse body)

(* A history in the shape of 13 Dec: Joss claims c1 on module ci, extends into tool, commits, falls silent; Mona is
   refused tool twice in a row, then Joss closes and Mona is granted tool. Minutes are counted from 0. *)
let at m = 1000. +. (m *. 60.)

let history =
  let e fmt = Printf.ksprintf ev fmt in
  [ e {|{"kind":"claim","t":%f,"agent":"Joss","card":"c1"}|} (at 0.);
    e {|{"kind":"extend","t":%f,"agent":"Joss","card":"c1","module":"tool","granted":true}|} (at 1.);
    e {|{"kind":"verified","t":%f,"agent":"Joss","card":"c1","commit":"abc"}|} (at 5.);
    e {|{"kind":"commit","t":%f,"agent":"Joss","card":"c1","commit":"abc"}|} (at 5.);
    e {|{"kind":"claim","t":%f,"agent":"Mona","card":"c2"}|} (at 40.);
    e {|{"kind":"extend","t":%f,"agent":"Mona","card":"c2","module":"tool","granted":false,"holder":"Joss","other":"c1"}|} (at 50.);
    e {|{"kind":"extend","t":%f,"agent":"Mona","card":"c2","module":"tool","granted":false,"holder":"Joss","other":"c1"}|} (at 51.);
    e {|{"kind":"done","t":%f,"agent":"Joss","card":"c1"}|} (at 60.);
    e {|{"kind":"extend","t":%f,"agent":"Mona","card":"c2","module":"tool","granted":true}|} (at 61.) ]

let cards =
  Motif.cards_of_board
    [ card {|{"id":"c1","module":"ci","surface":["ci","tool"],"extended":["tool"]}|}; card {|{"id":"c2","module":"claim","surface":["claim"]}|} ]

let acts (i : Motif.instance) = List.map (fun (s : Motif.step) -> s.act) i.steps

let quiet_tests () =
  let found = Motif.find ~term_minutes:25 ~cards history in
  let quiet = List.filter (fun (i : Motif.instance) -> i.kind = Motif.Quiet_holder) found in
  check "SITE-42 a quiet holder instance is claim, last sign, lease out, the refused asks as one step, the release and the grant"
    (match quiet with
    | [ i ] -> (
        match acts i with
        | [ Claimed; Last_sign Git.Commit; Lease_ran_out; Refused r; Released Closed; Granted "tool" ] ->
            r.times = 2 && r.asker = "Mona" && r.module_ = "tool" && Float.round r.silent_minutes = 45.
        | _ -> false)
    | _ -> false);
  check "SITE-42 a step lights the modules held then, and an ask draws the asker's module to the module asked for"
    (match quiet with
    | [ i ] ->
        List.map (fun (s : Motif.step) -> s.nodes) i.steps
        = [ [ "ci" ]; [ "ci"; "tool" ]; [ "ci"; "tool" ]; [ "claim"; "tool" ]; [ "ci"; "tool" ]; [ "claim"; "tool" ] ]
        && (List.nth i.steps 3).asks = [ { Motif.from_ = "claim"; to_ = "tool" } ]
    | _ -> false);
  let busy = List.map (fun (e : Git.event) -> if e.t = at 5. && e.kind = Git.Commit then { e with t = at 45. } else e) history in
  check "SITE-42 an ask refused while the holder is heard from within the lease term is no quiet holder"
    (List.for_all (fun (i : Motif.instance) -> i.kind = Motif.Work) (Motif.find ~term_minutes:25 ~cards busy))

let work_tests () =
  let work = List.filter (fun (i : Motif.instance) -> i.kind = Motif.Work) (Motif.find ~term_minutes:25 ~cards history) in
  check "SITE-43 a card's work is its claim, verified, committed and closed, and a claim closed with no commit is none"
    (List.map acts work = [ [ Claimed; Verified; Committed "abc"; Released Closed ] ]);
  let json = Replay.json ~term_minutes:25 (Motif.find ~term_minutes:25 ~cards history) in
  let steps = match json with `List (q :: _) -> Jx.list (List.hd (Jx.list q "instances")) "steps" | _ -> [] in
  check "SITE-43 every step written for the page has its time, agent, act and a sentence that names the lease"
    (List.length steps = 6 && Jx.str (List.nth steps 2) "act" = "lease runs out"
    && Jx.str (List.nth steps 3) "says" <> "" && Jx.str (List.nth steps 3) "agent" = "Mona")

let edge_tests () =
  let raw = card {|{"things":[{"id":"type Event","owner":"types"}],"edges":[{"from":"dynamics","to":"type Event","does":"read"},{"from":"a","to":"b","carries":"Card"},{"from":"a","to":"ref p8-board","does":"read"}]}|} in
  let played = Result.get_ok (Played.of_schematic raw) in
  let types = match Played.json played with `List l -> List.map (fun e -> Jx.field e "type") l | _ -> [] in
  check "SITE-44 an edge names the global type it carries or the type thing it reaches, with no definition and no samples until the types module defines it"
    (List.map (fun t -> Jx.str_opt t "name") types = [ Some "Event"; Some "Card"; None ]
    && Jx.field (List.hd types) "definition" = `Null && Jx.list (List.hd types) "samples" = []);
  check "SITE-44 an edge with no end is refused, never dropped"
    (Result.is_error (Played.of_schematic (card {|{"edges":[{"from":"a"}]}|})))

let () =
  quiet_tests ();
  work_tests ();
  edge_tests ();
  finish ()
