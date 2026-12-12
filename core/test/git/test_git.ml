(* Reading the log and the board's events. No Git is run. *)
open P8core
open Support

let git_tests () =
  let log = "abc\x1fStock\x1f100\x1fstock: one\n\nClause: STK-1: one\n\x1e\ndef\x1fp8\x1f200\x1fshop: x\n\n{\"kind\": \"claim\", \"t\": 1.5, \"agent\": \"Stock\", \"card\": \"stock\", \"project\": \"shop\"}\n\x1e\n" in
  let commits = Git.parse_log log in
  check "a log is split into commits" (List.map (fun (c : Git.commit) -> (c.sha, c.author, c.time)) commits = [ ("abc", "Stock", 100.); ("def", "p8", 200.) ]);
  (match Git.event_of_body "{\"kind\": \"claim\", \"t\": 1.5, \"agent\": \"Stock\", \"card\": \"stock\"}\n" with
  | Some e -> check "a board event is read from a commit body" (e.kind = "claim" && e.t = 1.5 && e.agent = Some "Stock" && e.card = Some "stock")
  | None -> check "a board event is read from a commit body" false);
  check "a body that is not an event is skipped" (Git.event_of_body "just words" = None && Git.event_of_body "{broken" = None)

let () =
  git_tests ();
  finish ()
