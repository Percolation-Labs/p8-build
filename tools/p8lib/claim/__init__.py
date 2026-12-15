"""What an agent does with a card besides claiming it, which is p8b's: say what it needs, test, commit inside it, close it."""
from __future__ import annotations

import os, sys

from p8lib.gitio import Args, ROOT
from p8lib.record import all_cards, event, held_now
from p8lib.sync import delivered
from p8lib.jurisdiction import module_of_path, owner_of
from p8lib.claim.committing import cmd_commit as cmd_commit, cmd_done as cmd_done
from p8lib.claim.flags import place
from p8lib.claim.proving import run_tests, tests_of

def cmd_need(a: Args) -> None:
    """Record that the work needs something outside the box. The file is not edited."""
    cid, owner = owner_of(a.path, all_cards())
    event("need", agent=a.agent, path=a.path, why=a.why, card=cid, holder=owner)
    delivered()  # said done only once origin holds it
    where = place(a.path, all_cards())
    print("logged. %s is %s. Do not edit it. Work around it or stop and report." % (a.path, where))
    mine, module = held_now(a.agent), module_of_path(a.path)
    if mine and module and cid is None:
        print('Or take it into your own card, since nobody holds it: p8 claim %s --module %s --agent %s --why "..."' % (mine, module, a.agent))

def cmd_test(a: Args) -> None:
    """Run the tests of one module where the schematic says they are, as p8 done does, and record the run."""
    rc, secs, out = run_tests(tests_of(a.module, lambda home: os.path.isdir(os.path.join(ROOT, home))))
    event("test", agent=a.agent, module=a.module, rc=rc, secs=secs)
    print("\n".join(out.strip().splitlines()[-25:]))
    sys.exit(rc)
