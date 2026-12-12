# Commits are written as specs

A commit message says what the system must now do. It does not describe the edit.

## Shape

```
<module>: <what is now true, in one line>

<Two or three sentences on the behaviour, for a reader who has not seen the diff.>
```

`./p8 commit` adds the `Card:`, `Agent:` and `Clauses:` lines for you.

## Clauses

- An acceptance clause is one statement that something must behave a certain way. It has an id such as `STK-2`.
- Clauses are introduced only in interface commits, as lines of the form `Clause: STK-2: text`.
- A later commit retires one with `Supersedes: STK-2`.
- An implementation commit names the clauses it satisfies with `--clauses "STK-1, STK-2"`. It does not invent new ones.
- A test may gate a merge only if its docstring starts with the id of a live clause.

## Good and bad

Good: `stock: a reservation never exceeds what is available`
Bad: `fix reserve bug`, `update _impl`, `wip`
