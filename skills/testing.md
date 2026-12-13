# Testing

Run `p8 settings` first. `testing.mode` says when you may write tests. `testing.cap_per_surface` says how many tests may gate one surface. See `settings.md`.

## Where tests run

- In your own workspace you run your own box's tests and nothing else.
- Local verification is your job. `p8 verify` runs the schematic check and the project's tests on your machine. It must finish inside `testing.local_budget_secs`, one minute by default. `p8 pr` refuses work that was not verified.
- A break on the trunk that `p8 verify` would have caught is your failure, not a failed prediction of independence. The trunk build is there to find what could not be seen from one box.
- Nothing runs on a pull request or a branch. The project's tests run on the agent's machine before a commit stands, and centrally in one place, the build of the trunk.
- If that build breaks, `p8 find-break` names the commit, the card and the agent. Expect a postmortem, not a queue.

## The two modes

**after-interfaces** (the default)

1. Prove the interfaces. The contracts exist, the fakes pass them and the code runs end to end through every arrow on the schematic. The acceptance tests are the proof.
2. Until that is true, write no gating tests. Scratch tests in `tests/<module>/scratch_*.py` are fine. They help you and gate nothing.
3. Then harden. Add a gating test only where there is risk.

**as-you-go**

You may add gating tests while you build. The cap and the earning rule below still apply.

## Where the risk is

- A planted fault that no test catches. Run the fault planter and read the survivors.
- A boundary that has leaked.
- A contract that changed.
- A clause with no test at all.

Behaviour that an acceptance test already catches is not a risk. Do not test it again lower down.

## The cap

- Each surface may have at most `cap_per_surface` gating tests. `p8 check` fails over the cap.
- Adding a test to a full surface means removing or merging another in the same commit.
- A test earns its place by catching a planted fault that no other test catches. A test that catches nothing of its own is the first to go.
- Every gating test names a live clause at the start of its docstring.

## What a good test looks like

- One clause, exercised through the interface, never through `_impl`.
- It runs in well under a second.
- It checks behaviour a caller depends on. It does not check log wording, error wording or private structure unless a clause says so.
