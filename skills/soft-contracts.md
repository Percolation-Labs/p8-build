# Soft contracts: design language, product language and philosophy

Some contracts are not code. They are decided and signed off before a project starts, the same as the schematic and the interfaces. People forget this step, build something and find out later that it has no shared look, no shared words and no stated point of view.

## The three soft contracts

- **Philosophy.** What the product believes and refuses. A short list of statements an agent can decide from.
- **Language.** The words the product uses and the words it never uses. One word for one thing, in the interface, the code and the commits.
- **Design language.** How it looks and behaves, shown in HTML mockups. A mockup is the contract. Prose about a look is not.

They live in `.p8/contracts/` as `philosophy.md`, `language.md` and `design/*.html`. Writing them may need research first. That research is part of the design stage.

## Rules

- No card that builds something a person sees or reads is claimed until the soft contracts are signed off.
- You build to the mockups and you use the words in `language.md`. You do not invent a second look or a second word.
- There is only ever one way to do a thing. If you find two, one of them is a mistake.

## Ambiguity is a smell

- If you had to choose between two readings, a contract or the philosophy is missing a line. That is a defect in the contracts and it is never accepted as normal.
- You still decide and carry on. Record it with `p8 decide`, and say which contract should have answered it.
- At the retro each recorded decision is closed by adding the missing line to a contract, the philosophy or a setting, so the next agent does not meet the same question.
