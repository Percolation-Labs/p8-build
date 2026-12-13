type answer = Free | Held of { hold : Lease.hold; left : float option } | Lapsed of Lease.hold

let answer ?step_cap_minutes seen ~now ~term_minutes ~holds path =
  match Lease.ask ?step_cap_minutes ~now ~term_minutes seen ~holds ~card:"" ~things:[ Lease.File path ] with
  | Lease.Granted -> Free
  | Lease.Refused ((hold, left) :: _) -> Held { hold; left }
  | Lease.Taken_over ((hold, _) :: _) -> Lapsed hold
  | Lease.Refused [] | Lease.Taken_over [] -> Free

let held (h : Lease.hold) =
  [ ("card", `String h.card); ("holder", `String h.holder); ("kept", `Bool (match h.by with Lease.Kept -> true | Lease.In_hand -> false)) ]

let until ~now m =
  let at = Unix.gmtime (now +. (m *. 60.)) in
  Printf.sprintf "%02d:%02d" at.tm_hour at.tm_min

let line ~now path = function
  | Free -> `Assoc [ ("path", `String path) ]
  | Lapsed h -> `Assoc ((("path", `String path) :: held h) @ [ ("lapsed", `Bool true) ])
  | Held { hold; left = None } -> `Assoc (("path", `String path) :: held hold)
  | Held { hold; left = Some m } ->
      `Assoc ((("path", `String path) :: held hold) @ [ ("left", `Float m); ("until", `String (until ~now m)) ])

let run (p : Project.t) paths =
  let term = Asking.term p.config.raw_config in
  match (Clock.now (), Ground.read_board p []) with
  | Error e, _ | _, Error e -> prerr_endline ("p8b: could not read the clock or the board, so nobody's hold is known: " ^ e); 1
  | Ok now, Ok (seen, holds) ->
      let step_cap_minutes = Asking.step_cap p.config.raw_config ~term in
      List.iter (fun path -> print_endline (Jx.to_line (line ~now path (answer ~step_cap_minutes seen ~now ~term_minutes:term ~holds path)))) paths;
      0
