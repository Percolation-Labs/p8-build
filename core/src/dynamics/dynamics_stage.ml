let term_minutes config =
  match Jx.int_opt (Jx.field config "flow") "quiet_minutes" with Some n when n > 0 -> n | Some _ | None -> 10

let when_ t =
  let g = Unix.gmtime t in
  let months = [| "Jan"; "Feb"; "Mar"; "Apr"; "May"; "Jun"; "Jul"; "Aug"; "Sep"; "Oct"; "Nov"; "Dec" |] in
  Printf.sprintf "%02d %s %02d:%02d" g.tm_mday months.(g.tm_mon) g.tm_hour g.tm_min

let line (i : Dynamics.instance) =
  let what, at, agent =
    match i.verdict with
    | Dynamics.Escaped f -> ("ESCAPE  " ^ Dynamics.escape_words f.escape, f.at, f.actor)
    | Dynamics.Running step -> ("running at " ^ step, i.opened, i.holder)
    | Dynamics.Fits step -> ("fits, closed by " ^ step, i.opened, i.holder)
  in
  Printf.sprintf "%s  %-15s %-44s %-8s %s" (when_ at) i.sequence i.card agent what

let escaped (i : Dynamics.instance) = match i.verdict with Dynamics.Escaped _ -> true | Dynamics.Running _ | Dynamics.Fits _ -> false
let running (i : Dynamics.instance) = match i.verdict with Dynamics.Running _ -> true | Dynamics.Escaped _ | Dynamics.Fits _ -> false

let lines (r : Dynamics.report) =
  let fits i = not (escaped i || running i) in
  let unread (t, why) = Printf.sprintf "%s  unread: %s" (when_ t) why in
  List.concat_map (fun keep -> List.map line (List.filter keep r.instances)) [ escaped; running; fits ] @ List.map unread r.unread

let summary (r : Dynamics.report) =
  let count keep = List.length (List.filter keep r.instances) in
  Printf.sprintf "%d instances of %d sequences: %d fit, %d running, %d escaped; %d events unread"
    (List.length r.instances) (List.length Dynamics.declared)
    (count (fun i -> not (escaped i || running i))) (count running) (count escaped) (List.length r.unread)

let stage (c : Registry.context) _ =
  let p = c.project in
  match Git.read_events p.root ~project:p.schematic.name with
  | Error e -> Stage.fail ("could not read the board's history: " ^ e)
  | Ok events ->
      let r = Dynamics.check ~term_minutes:(term_minutes p.config.raw_config) Dynamics.declared events in
      let judge = if List.exists escaped r.instances then Stage.fail else Stage.pass in
      judge ~detail:(lines r) (summary r)

let () =
  Registry.register
    { name = "dynamics"; after = [ "db" ]; summary = "check the declared sequences against the board's history";
      options = []; flags = []; opt_in = false; raw = None;
      make = (fun c -> { Stage.name = "dynamics"; gates = false; run = stage c }) }
