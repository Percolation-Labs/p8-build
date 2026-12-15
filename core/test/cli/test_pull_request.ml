(* What p8b pr decides with no repository: the page that opens a pull request, the ADR sections and the decision block. *)
open P8core
open Support

let () =
  let page = "open: https://github.com/o/r/compare/main...pr/x?expand=1" in
  check "BLD-14 an origin on GitHub, in each form Git takes it, opens the pull request page"
    (List.for_all (fun u -> Pull_request.next_step u "pr/x" = page)
       [ "git@github.com:o/r.git"; "https://github.com/o/r"; "ssh://git@github.com/o/r.git"; "https://me@github.com/o/r/"; "git@github.com/o/r" ]);
  check "BLD-14 any other origin is given the plain Git steps that land the branch"
    (String.starts_with ~prefix:"This origin has no page p8 knows" (Pull_request.next_step "/tmp/origin.git" "pr/x")
    && String.starts_with ~prefix:"This origin" (Pull_request.next_step "https://github.com/" "pr/x"));
  let full = "## Context\nc\n## Decision\nd\n## Consequences\ne\n## Alternatives rejected\nf\n" in
  check "SET-3 a description needs text under each of the four ADR sections, and names the missing, then the empty"
    (Pull_request.gaps full = []
    && Pull_request.gaps "## Context\n\n## Decision\nd\n" = [ "## Consequences"; "## Alternatives rejected"; "## Context" ]);
  check "ADR-2 the decision block goes before the trailers of a message, or at its end"
    (Pull_request.with_decision "store: x\n\nbody\n\nCard: c\nAgent: A" "Decision: y" = "store: x\n\nbody\n\nDecision: y\n\nCard: c\nAgent: A\n"
    && Pull_request.with_decision "store: x" "Decision: y" = "store: x\n\nDecision: y\n");
  finish ()
