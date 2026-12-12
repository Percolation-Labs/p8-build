# Code quality

Code quality comes before features. A card that ships a feature in poor code is not done. If you run short of time, ship less and ship it clean.

Run `p8 settings`. The `quality` settings hold the limits that `p8 check` enforces. Read the language pack in `.p8/skills/packs/` for the language you are writing.

## Rules in every language

- Everything is typed. Every function says what it takes and what it returns. Every piece of data that crosses a boundary has a declared shape.
- Say a thing once. Before you write a helper, look for one in the interfaces you may read. If the same logic is needed in two boxes it belongs in a shared utility contract, so ask for it with `p8 need` and do not copy it.
- Keep functions small. A function does one thing. `p8 check` fails a function that is longer or more branched than the limits in the settings.
- No dead code, no commented-out code and no speculative options. Build what a clause asks for.
- Names say what a thing is in the words of the contract. Do not invent a second word for something the contract already names.
- Errors are part of the contract. Raise the errors the interface declares and no others. Never swallow an error to make a test pass.
- No hidden state. No module-level mutable values and no singletons. What a part needs is passed in to `build`.
- A comment says why. The code says what.

## Before you commit

1. Run `p8 check`. It must pass.
2. Read your own diff once as a reviewer. Remove anything a clause did not ask for.
3. If you had to break a rule here, say so in the commit message with the reason. Do not hide it.
