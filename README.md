# shop-v0

A small three-tier shop, built to try the P8 Build process with several agents in one working directory.

- `.p8/schematic.json` is the source: boxes, arrows and the cards on the board.
- `.p8/skills/` holds the rules agents follow.
- `shop/<module>/interface.py` is a contract. `shop/<module>/_impl/` is a box that one agent builds.
- `fakes/` holds in-memory fakes made from the contracts.
- `./p8` is a v0 stand-in for the core: board, claims, commits, checks and the event log.
