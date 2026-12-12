type status = Pass | Fail | Skip
type outcome = { status : status; summary : string; detail : string list }
type t = { name : string; gates : bool; run : report list -> outcome }
and report = { stage : t; outcome : outcome; seconds : float; cpu : float }

let pass ?(detail = []) summary = { status = Pass; summary; detail }
let fail ?(detail = []) summary = { status = Fail; summary; detail }
let skip summary = { status = Skip; summary; detail = [] }

(* The coarsest processor clock we build for: darwin-arm64 counts in hundredths of a second. A reading under one
   of those is real work the clock could not resolve, so it is printed as less than a tick and never as none. *)
let tick = 0.01

let cpu_word ?(unit = "c") ~ran cpu =
  if ran && cpu < tick then Printf.sprintf "<%.2f%s" tick unit else Printf.sprintf "%.2f%s" cpu unit

(* Processor seconds spent by this program and by the commands it waited for. A machine other work is running
   slows the clock and not this, so a busy machine cannot be read as a slow build. *)
let processor () =
  let t = Unix.times () in
  t.tms_utime +. t.tms_stime +. t.tms_cutime +. t.tms_cstime

let run ?(earlier = []) stage =
  let t0 = Unix.gettimeofday () and c0 = processor () in
  let outcome = try stage.run earlier with e -> fail ("the stage crashed: " ^ Printexc.to_string e) in
  { stage; outcome; seconds = Unix.gettimeofday () -. t0; cpu = processor () -. c0 }

let skipped stage why = { stage; outcome = skip why; seconds = 0.; cpu = 0. }
let word = function Pass -> "PASS" | Fail -> "FAIL" | Skip -> "SKIP"
let role r = if r.stage.gates then "gates" else "reports"

let times ~seconds ~cpu = Printf.sprintf "%.2fs clock, %s cpu" seconds (cpu_word ~unit:"s" ~ran:(seconds > 0.) cpu)

let line r =
  Printf.sprintf "%-7s %-4s %7.2fs %8s  %-7s  %s" r.stage.name (word r.outcome.status) r.seconds
    (cpu_word ~ran:(r.seconds > 0.) r.cpu) (role r) r.outcome.summary

let gate_failed reports =
  List.filter_map (fun r -> if r.stage.gates && r.outcome.status = Fail then Some r.stage.name else None) reports

let markdown reports =
  let row r =
    Printf.sprintf "| %s | %s | %.2f | %s | %s | %s |" r.stage.name (word r.outcome.status) r.seconds
      (cpu_word ~unit:"" ~ran:(r.seconds > 0.) r.cpu) (role r) r.outcome.summary
  in
  String.concat "\n"
    ([ "| stage | result | clock | cpu | role | summary |"; "|---|---|---:|---:|---|---|" ] @ List.map row reports)
  ^ "\n"
