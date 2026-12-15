# Code quality

Code quality comes before features. A card that ships a feature in poor code is not done. If you run short of time, ship less and ship it clean.

Run `p8 settings`. The `quality` settings hold the limits that `p8 check` enforces. Read the language pack in `.p8/skills/packs/` for the language you are writing: `python.md` for Python, `ocaml.md` for OCaml.

## Rules in every language

- Everything is typed. Every function says what it takes and what it returns. Every piece of data that crosses a boundary has a declared shape.
- Say a thing once. Before you write a helper, look for one in the interfaces you may read. If the same logic is needed in two boxes it belongs in a shared utility contract, so ask for it with `p8 need` and do not copy it.
- Keep files small. A source file has a cap (`quality.max_file_lines`). At the cap, split it: move shared helpers into a utility module, or break the file into the parts it already has. Do not go so fine that each function has its own file. Small files are what let several agents work at once. One big file is a queue with one agent at its head.
- A shared utility is built by someone who is not waiting on it. If two agents both need the same utility, neither of them writes it. Another agent holds it and builds it behind a contract, while they carry on against a fake.
- Keep functions small. A function does one thing. `p8 check` fails a function that is longer or more branched than the limits in the settings.
- No dead code, no commented-out code and no speculative options. Build what a clause asks for.
- Names say what a thing is in the words of the contract. Do not invent a second word for something the contract already names.
- Errors are part of the contract. Raise the errors the interface declares and no others. Never swallow an error to make a test pass.
- No hidden state. No module-level mutable values and no singletons. What a part needs is passed in to `build`.
- A comment says why. The code says what.

## Extend Git

Use Git wherever it provides the required capability. Before building storage, hashing, tree manipulation, history, staging, merging, worktree management or transport, check Git's commands and plumbing and established integrations. P8 adds the project's ownership, coordination, verification and publication workflow around those capabilities.

A custom replacement must identify the capability Git lacks or provide measurements showing why the available implementation cannot meet the requirement. Record that evidence and the alternatives in the decision carried by the commit or PR. Prefer batching or an established integration before reproducing Git internals. Existing custom implementations are candidates for review, not precedent for new duplication.

Keep ordinary Git tools usable. Scope a restriction to the shared state it protects and the guarantee that would be lost; preserve the coordination checks when changing how an operation is implemented.

## Holding a module others depend on

- Everyone who needs a module gets a say in its contract before it is published, with `p8 need`. Before you publish or change an interface, read the needs addressed to it: `p8 hear --kind need --last 30`.
- Merge them into one lean contract: the smallest set of operations that serves all of them, never one operation per agent that asked, never an option only one caller wants. Answer each in the commit that publishes it: `Answers: <agent>: <what they needed>: taken in`, or `: refused, <reason>`. Then tell each on the bus.
- Widen a contract; do not break it. Taking something away needs every agent that uses it to agree first, on the bus. Once a contract is published you build against it and nothing else.

## Soft contracts

- Philosophy (what the product believes and refuses), language (one word for one thing, in the interface, the code and the commits) and design language (HTML mockups, never prose about a look) are contracts too. They live in `.p8/contracts/` as `philosophy.md`, `language.md` and `design/*.html`, and are signed off before a project starts.
- No card that builds something a person sees or reads is claimed until they are signed off. Build to the mockups and use the words in `language.md`. There is only ever one way to do a thing: if you find two, one of them is a mistake.
- An ambiguity is a defect in the contracts, never normal. Decide and record it, naming the contract that should have answered; it is closed when the missing line is added.

## Before you commit

1. Run `p8 check`. It must pass.
2. Read your own diff once as a reviewer. Remove anything a clause did not ask for.
3. If you had to break a rule here, say so in the commit message with the reason. Do not hide it.
