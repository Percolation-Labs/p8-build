type status = Pass | Fail | Skip
type outcome = { status : status; summary : string; detail : string list }
type t = { name : string; gates : bool; run : report list -> outcome }
and report = { stage : t; outcome : outcome; seconds : float }

let pass ?(detail = []) summary = { status = Pass; summary; detail }
let fail ?(detail = []) summary = { status = Fail; summary; detail }
let skip summary = { status = Skip; summary; detail = [] }

let run ?(earlier = []) stage =
  let t0 = Unix.gettimeofday () in
  let outcome = try stage.run earlier with e -> fail ("the stage crashed: " ^ Printexc.to_string e) in
  { stage; outcome; seconds = Unix.gettimeofday () -. t0 }

let skipped stage why = { stage; outcome = skip why; seconds = 0. }
let word = function Pass -> "PASS" | Fail -> "FAIL" | Skip -> "SKIP"
let role r = if r.stage.gates then "gates" else "reports"

let line r =
  Printf.sprintf "%-7s %-4s %7.2fs  %-7s  %s" r.stage.name (word r.outcome.status) r.seconds (role r) r.outcome.summary

let gate_failed reports =
  List.filter_map (fun r -> if r.stage.gates && r.outcome.status = Fail then Some r.stage.name else None) reports

let markdown reports =
  let row r =
    Printf.sprintf "| %s | %s | %.2f | %s | %s |" r.stage.name (word r.outcome.status) r.seconds (role r) r.outcome.summary
  in
  String.concat "\n" ([ "| stage | result | seconds | role | summary |"; "|---|---|---:|---|---|" ] @ List.map row reports) ^ "\n"
