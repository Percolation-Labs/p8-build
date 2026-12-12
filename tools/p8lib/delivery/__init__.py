"""Delivery: verify locally, deliver as a pull request written as an ADR, follow main, trace a break.

Uses: gitio, record, settings, sync, jurisdiction.

The interface of this module. The bodies still live in tools/p8.py and move here in the next commit.

    cmd_guard(a: Args) -> None
        Install the hook that refuses a push to main while pull requests are required.
    adr_gaps(body: str) -> list[str]
        The ADR sections a description lacks, then the ones it has with no text under them.
    with_decision(msg: str, block: str) -> str
        A commit message with the decision block added, before its trailers if it ends in trailers.
    carry_decision(title: str, body: str) -> None
        The decision goes into Git inside the message of the last commit of the pull request, as a block that starts "Decision:".
    deliver_branch(branch: str) -> None
        Push the work to origin as a branch, or make the branch locally when there is no origin.
    cmd_pr(a: Args) -> None
        Push the work as a branch.
    cmd_find_break(a: Args) -> None
        The local, Python-only tracer: which commit broke the tests.
    undelivered(mine: str, theirs: str) -> list[str]
        The local commits that main on origin does not hold yet, newest first.
    replayed_on(onto: str, later: list[str]) -> str
        The same trees on a new parent, so files and index stay as they are.
    unlanded(ref: str) -> list[str]
        The commits of a branch that change a file and whose change main on origin does not hold.
    landed_branches() -> list[str]
        The pr/* branches on origin that main on origin now holds in full.
    say_landed() -> None
        Name the pull request branches that main on origin holds in full.
    cmd_follow(a: Args) -> None
        Bring the workspace's main in step with main on origin after a pull request has landed.
    follow_main(mine: str, theirs: str) -> None
        Put the local commits origin does not have on top of main on origin, without touching a file.
    cmd_verify(a: Args) -> None
        What a contributor owes before delivering: the schematic check and the project's tests, on their own machine, inside the time budget.
"""
from p8 import (  # noqa: F401
    HOOK,
    cmd_guard,
    ADR_SECTIONS,
    adr_gaps,
    with_decision,
    carry_decision,
    deliver_branch,
    cmd_pr,
    cmd_find_break,
    undelivered,
    replayed_on,
    unlanded,
    landed_branches,
    say_landed,
    cmd_follow,
    follow_main,
    cmd_verify)
