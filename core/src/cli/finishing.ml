open Resolving
open Taking

(* The clauses this card's commits added that no test names: information, never a refusal. [LIST-3] *)
let say_untested a =
  let log = git a.p.root [ "log"; "--reverse"; "--format=%B%n==END==" ] in
  let mine block = List.exists (fun l -> String.trim l = "Card: " ^ a.card) (String.split_on_char '\n' block) in
  let added = List.concat_map (fun b -> if mine b then fst (Reusing.lines_of b) else []) (Reusing.split_end log) in
  let told = match Telling.clauses a.p None with Ok ls -> ls | Error _ -> [] in
  let bare = List.filter_map (fun l -> match String.split_on_char ' ' l with id :: _ when String.ends_with ~suffix:"  [no test names it]" l && List.mem id added -> Some id | _ -> None) told in
  if bare <> [] then
    printf "no test names %d of the clauses this card added: %s. The card is done all the same. A test that names one in its docstring guards it.\n" (List.length bare) (String.concat ", " bare)

(* The folders of HEAD that hold a module's tests: the homes the schematic gives it under tests/, or all the tests. *)
let tests_of a m =
  match List.find_opt (fun x -> Jx.str x "id" = m) (Jx.list a.p.schematic.raw "modules") with
  | None -> raise (Stop (sprintf "p8: no module %s in the schematic, so it has no tests to run." m))
  | Some x ->
      let homes = match Jx.strings x "homes" with [] -> [ "tests/" ^ m ] | hs -> hs in
      let there h = List.hd (String.split_on_char '/' h) = "tests" && Result.value (run a.p.root [ "ls-tree"; "HEAD"; h ]) ~default:"" <> "" in
      match List.filter there homes with [] -> [ "tests" ] | own -> own

(* What settles a module's tests on the trunk as it stands, so done does not run them again: each of its own tests
   passed here on the content it would run on now, or, for a module with none, what a commit verified on this very
   tree. A run that skipped a test settles nothing. *)
let settled a m events =
  let said = function Some s when s <> "" && not (has "skipped" s) -> Some s | _ -> None in
  if tests_of a m <> [ "tests" ] then said (Verifying.standing_of ~tool:a.tool ~root:a.p.root m)
  else
    let tree = line a.p.repo [ "rev-parse"; "HEAD^{tree}" ] in
    let last = List.find_opt (fun (e : Git.event) -> e.kind = Git.Verified && Jx.str_opt e.json "tree" = Some tree) (List.rev events) in
    said (Option.map (fun (e : Git.event) -> Jx.str e.json "summary") last)

(* The module's tests run on the last commit in a clean copy of it, or what already settles them. *)
let proof a m events =
  match settled a m events with
  | Some s -> (0, 0., s)
  | None -> (
      match Verifying.of_tool ~tool:a.tool ~root:a.p.root ~tests:(tests_of a m) Surface.Commit "HEAD" with
      | { Verifying.failure = Some f; detail; secs; _ } -> (1, secs, detail ^ "\n" ^ f)
      | { Verifying.summary; secs; _ } -> (0, secs, summary))

let tail n text = let ls = String.split_on_char '\n' (String.trim text) in String.concat "\n" (List.filteri (fun i _ -> i >= List.length ls - n) ls)

(* Stop: what this command wrote did not reach origin, so it is not done, and the events only this clone holds are named. *)
let stranded (p : Project.t) why =
  let tip r = Result.to_option (Result.map String.trim (run p.repo [ "rev-parse"; "-q"; "--verify"; r ])) in
  let span = match (tip "refs/heads/p8-board", tip "refs/remotes/origin/p8-board") with Some m, Some t -> Some (t ^ ".." ^ m) | m, _ -> m in
  let left = Option.fold ~none:[] ~some:(fun s -> lines (Result.value (run p.repo [ "log"; "--reverse"; "--format=%s"; s ]) ~default:"")) span in
  raise (Stop (sprintf "p8: %s. %s" why (if left = [] then "Nothing was written." else sprintf "Only this clone's board holds: %s. They are not on origin, so they are not done; the next p8 command that reaches origin delivers them first (p8 sync)." (String.concat "; " left))))

(* Origin holds what this command wrote, or the command says it was not done. *)
let delivered a =
  match Board.sync ~tool:a.entry a.p.repo with  (* none and nothing to do with no origin, or offline *)
  | Ok [] -> ()
  | Ok dropped -> raise (Stop (sprintf "p8: dropped, the card had changed on origin first, so origin does not hold: %s. That was not done." (String.concat "; " dropped)))
  | Error why -> stranded a.p why

let finish a =
  let blob, card = Committing.held a in
  if card.no_commit = None && Recording.mine a.p a.card = [] then
    raise (Stop (sprintf "p8: no commit carries 'Card: %s', so there is no work to close. Commit it with p8 commit. A card that needs no commit says so in the schematic: \"no_commit\": \"<the reason>\". The card stays open." a.card));
  let events = match Ground.board_events a.p with Ok es -> es | Error e -> raise (Stop ("p8: " ^ e)) in
  Recording.refuse_unverified a.p a.card a.agent events;
  let rc, secs, out = proof a card.module_ events in
  record a (Event_types.Test { agent = a.agent; module_ = card.module_; rc; secs }) (sprintf "%s ran the %s tests" a.agent card.module_);
  if rc <> 0 then (print_endline (tail 25 out); raise (Stop "p8: contract tests fail, card stays open"));
  let summary = match List.rev (String.split_on_char '\n' (String.trim out)) with l :: _ -> l | [] -> "" in
  if has "skipped" summary || not (has "passed" summary) then
    raise (Stop (sprintf "p8: contract tests did not all run (%s). A skipped test proves nothing, card stays open" summary));
  let wrote = Board.write_card ~follow:[ State.follower ~worked:a.worked a.p ] a.p.repo ~project:a.p.schematic.name ~blob:(Some blob) { card with status = Card_types.Done }
      { Board.author = a.agent; body = Event_types.Done { agent = a.agent; card = a.card; held_by = None; by = None; why = None; silent_minutes = None; step = None; of_ = None; note = None }; say = sprintf "%s closed %s" a.agent a.card } in
  if wrote <> Ok true then raise (Stop "p8: the card changed while the tests ran, try again");
  let gone = Ledger.release a.p a.card in
  delivered a;
  printf "card %s done\n" a.card;
  say_untested a;
  if gone <> [] then
    printf "gave up %d open file(s): %s. The trunk holds what their copies held, all but any named above as kept.\n" (List.length gone) (String.concat ", " gone)

let main words =
  match Committing.ask_of words with
  | Error e -> prerr_endline ("p8b: " ^ e); 2
  | Ok a -> (try finish a; 0 with Stop said -> flush stdout; prerr_endline said; 1 | Refused rc -> flush stdout; rc)
