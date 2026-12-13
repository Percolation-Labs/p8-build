# Commits are written as specs

A commit message says what the system must now do. It does not describe the edit.

## Shape

```
<module>: <what is now true, in one line>

<Two or three sentences on the behaviour, for a reader who has not seen the diff.>
```

`p8 commit` adds the `Card:`, `Agent:` and `Clauses:` lines for you.

## Clauses

- An acceptance clause is one statement that something must behave a certain way. It has an id such as `STK-2`.
- A clause is introduced by the commit that makes it true, as a line of the form `Clause: STK-2: text`. What a module promises to others is introduced with its interface.
- A later commit retires one with `Supersedes: STK-2`.
- An implementation commit names the clauses it satisfies with `--clauses "STK-1, STK-2"`. When building shows a rule of the module that must hold from now on, the commit adds it as a new clause, with a test that names it. With no room for that test under `testing.cap_per_surface`, grow a story that is there, or record a need on the contract test. It never changes what the interface already promises.
- A test may gate a merge only if its docstring starts with the id of a live clause.

## Good and bad

Good: `stock: a reservation never exceeds what is available`
Bad: `fix reserve bug`, `update _impl`, `wip`
