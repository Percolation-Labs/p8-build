type answer = Free | Held of { hold : Lease.hold; left : float option } | Lapsed of Lease.hold

let answer ?step_cap_minutes seen ~now ~term_minutes ~holds thing =
  match Lease.ask ?step_cap_minutes ~now ~term_minutes seen ~holds ~card:"" ~things:[ thing ] with
  | Lease.Granted -> Free
  | Lease.Refused ((hold, left) :: _) -> Held { hold; left }
  | Lease.Taken_over ((hold, _) :: _) -> Lapsed hold
  | Lease.Refused [] | Lease.Taken_over [] -> Free

let held (h : Lease.hold) =
  [ ("card", `String h.card); ("holder", `String h.holder); ("kept", `Bool (match h.by with Lease.Kept -> true | Lease.In_hand -> false)) ]

let until ~now m =
  let at = Unix.gmtime (now +. (m *. 60.)) in
  Printf.sprintf "%02d:%02d" at.tm_hour at.tm_min

(* What is asked about, by its own key: a file by [path], a module's contract by [contract]. *)
let named = function Lease.File p -> ("path", `String p) | Lease.Contract m -> ("contract", `String m)

let line ~now thing = function
  | Free -> `Assoc [ named thing ]
  | Lapsed h -> `Assoc ((named thing :: held h) @ [ ("lapsed", `Bool true) ])
  | Held { hold; left = None } -> `Assoc (named thing :: held hold)
  | Held { hold; left = Some m } -> `Assoc ((named thing :: held hold) @ [ ("left", `Float m); ("until", `String (until ~now m)) ])

let run (p : Project.t) things =
  let term = Asking.term p.config.raw_config in
  match (Clock.now (), Ground.read_board p []) with
  | Error e, _ | _, Error e -> prerr_endline ("p8b: could not read the clock or the board, so nobody's hold is known: " ^ e); 1
  | Ok now, Ok (seen, holds) ->
      let step_cap_minutes = Asking.step_cap p.config.raw_config in
      List.iter (fun t -> print_endline (Jx.to_line (line ~now t (answer ~step_cap_minutes seen ~now ~term_minutes:term ~holds t)))) things;
      0
