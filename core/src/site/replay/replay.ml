open Motif

let str s = `String s
let strs l = `List (List.map str l)
let opt_str = function Some s -> `String s | None -> `Null
let agent (st : step) = Option.value st.agent ~default:"someone"
let listed = function [] -> "nothing" | l -> String.concat ", " l

let duration minutes =
  let m = int_of_float (Float.round minutes) in
  if m < 60 then Printf.sprintf "%d min" m else Printf.sprintf "%d h %d min" (m / 60) (m mod 60)

let clock t =
  let g = Unix.gmtime t in
  Printf.sprintf "%02d:%02d:%02d UTC" g.tm_hour g.tm_min g.tm_sec

let id_of = function Work -> "work" | Quiet_holder -> "quiet-holder"

let name_of = function
  | Work -> "a card's work: claimed, verified, committed, closed"
  | Quiet_holder -> "a quiet holder gives up what it held"

(* The minutes between the holder's last sign and a moment, read off the steps of its instance. *)
let last_sign (i : instance) =
  List.fold_left (fun acc st -> match st.act with Last_sign _ | Claimed -> Some st.t | Verified | Committed _ | Lease_ran_out | Refused _ | Released _ | Granted _ -> acc) None i.steps

let since_sign i t = Option.fold ~none:"" ~some:(fun l -> ", " ^ duration ((t -. l) /. 60.) ^ " after its holder's last sign") (last_sign i)

let refused_says ~term (i : instance) (r : refusal) =
  let over = r.silent_minutes -. float_of_int term in
  Printf.sprintf
    "%s asks for %s for the card %s and is refused%s. %s, who holds it on %s, had been silent on that card for %s: \
     its lease had run out %s before, so under the lease rule this ask takes the module at once."
    r.asker r.module_ r.asker_card
    (if r.times = 1 then "" else Printf.sprintf " %d times, the last at %s" r.times (clock r.until))
    i.holder i.card (duration r.silent_minutes) (duration over)

let released_says (i : instance) (st : step) = function
  | Closed -> Printf.sprintf "%s closes %s%s." (agent st) i.card (if i.kind = Quiet_holder then since_sign i st.t else "")
  | Handed_back -> Printf.sprintf "%s hands %s back%s." (agent st) i.card (since_sign i st.t)
  | Parked -> Printf.sprintf "%s is moved to the roadmap%s." i.card (since_sign i st.t)

let says ~term (i : instance) (st : step) =
  match st.act with
  | Claimed -> Printf.sprintf "%s claims %s, holding %s." (agent st) i.card (listed st.nodes)
  | Verified -> Printf.sprintf "%s's commit on %s is verified from a clean copy." (agent st) i.card
  | Committed c -> Printf.sprintf "%s commits %s on %s." (agent st) c i.card
  | Last_sign k ->
      Printf.sprintf "The last sign of %s on %s: %s. From here it says nothing on that card, holding %s." (agent st) i.card
        (Git.kind_name k) (listed st.nodes)
  | Lease_ran_out ->
      Printf.sprintf "%s has been silent on %s for %d minutes, flow.quiet_minutes: its lease on %s runs out. Nothing is recorded at this moment."
        i.holder i.card term (listed st.nodes)
  | Refused r -> refused_says ~term i r
  | Released r -> released_says i st r
  | Granted m -> Printf.sprintf "%s is granted %s." (agent st) m

let act_word = function
  | Claimed -> "claim" | Verified -> "verified" | Committed _ -> "commit" | Last_sign _ -> "last sign"
  | Lease_ran_out -> "lease runs out" | Refused _ -> "refused" | Released Closed -> "closed"
  | Released Handed_back -> "handed back" | Released Parked -> "parked" | Granted _ -> "granted"

let step_json ~term i (st : step) =
  let ask (a : ask) = `Assoc [ ("from", str a.from_); ("to", str a.to_) ] in
  `Assoc
    [ ("t", `Float st.t); ("agent", opt_str st.agent); ("act", str (act_word st.act)); ("says", str (says ~term i st));
      ("nodes", strs st.nodes); ("asks", `List (List.map ask st.asks)) ]

(* What a list of instances calls one: who, which card, and for a quiet holder how long it was silent and how often
   it was in someone's way. *)
let title (i : instance) =
  let refusals = List.filter_map (fun st -> match st.act with Refused r -> Some r | Claimed | Verified | Committed _ | Last_sign _ | Lease_ran_out | Released _ | Granted _ -> None) i.steps in
  match (i.kind, refusals) with
  | Quiet_holder, r :: _ ->
      let times = List.fold_left (fun n (x : refusal) -> n + x.times) 0 refusals in
      Printf.sprintf "%s silent on %s for %s; %s refused %d times" i.holder i.card (duration r.silent_minutes)
        (listed (List.sort_uniq compare (List.map (fun (x : refusal) -> x.asker) refusals))) times
  | Quiet_holder, [] | Work, _ -> Printf.sprintf "%s on %s" i.holder i.card

let instance_json ~term (i : instance) =
  let at = function (st : step) :: _ -> `Float st.t | [] -> `Null in
  `Assoc
    [ ("id", str (Printf.sprintf "%s/%s/%.0f" (id_of i.kind) i.card (match i.steps with st :: _ -> st.t | [] -> 0.)));
      ("card", str i.card); ("holder", str i.holder); ("title", str (title i)); ("from", at i.steps);
      ("to", at (List.rev i.steps)); ("steps", `List (List.map (step_json ~term i) i.steps)) ]

let json ~term_minutes instances =
  let motif k =
    let mine = List.filter (fun (i : instance) -> i.kind = k) instances in
    `Assoc [ ("id", str (id_of k)); ("name", str (name_of k)); ("instances", `List (List.map (instance_json ~term:term_minutes) mine)) ]
  in
  `List (List.map motif Motif.kinds)
