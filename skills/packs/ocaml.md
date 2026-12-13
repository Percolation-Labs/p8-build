# OCaml pack

These rules add to `code-quality.md`. They apply to all OCaml in the project, which today is the core, `core/src`.

OCaml makes choices and decision spaces explicit. Use that, and do not tolerate messiness. The rules are six concepts, not a checklist. The model of right is `core/src/lease/lease.ml`: read it before you write core code.

## Who judges what

- The machine: `p8 check` holds the cap of 300 lines on every tracked text file, `.ml` and `.mli` included. That is the only rule here it judges today. It measures the length and branches of Python functions only, so the caps on an OCaml function are a reviewer's to hold until the check reads OCaml.
- A reviewer: everything else below. Each rule says what the reviewer looks for. A breach is named by rule, file and function, as `p8 need` records it.

## 1. A choice is a type

Every decision space is a variant, so the compiler makes every caller handle every case. Absence is an `option`. Failure is a `result`. Nothing else stands in for them: no magic string, no `-1`, no all-zero hash meaning "delete", no `""` meaning "none", no `bool` argument that switches what a function does. A module never matches its own variant with a wildcard `_`, so adding a case breaks every place that must decide about it.

Right: the lease answers with a verdict, and each case carries what that case needs.

```ocaml
type verdict = Granted | Taken_over of (hold * outcome) list | Refused of (hold * float option) list
```

Wrong: `Watch.wanted` decides on strings, and reads `""` as "sent to nobody".

```ocaml
let to_ = Jx.str e.json "to" and from = Option.value e.agent ~default:"" in
let spoken = List.mem e.kind [ "note"; "steer"; "need" ] in
```

How it is judged: a reviewer looks for `match` or `=` on a string literal that names a state or a kind, `~default:""` or `~default:0` standing for "none", an `int` code carried inside the program, a `~flag:bool` argument, and `| _ ->` over a variant of the same module.

## 2. Parse at the edge, typed in the middle

Git output, JSON and text are parsed once, where they enter, into records and variants. A parse that can fail returns a `result` that says what was missing. After that no `Jx.t`, no tuple of anonymous strings and no unparsed line crosses a function boundary inside a module, let alone a module boundary.

Right: `Lease.holds` reads the board's cards once into `hold` records, and `Lease.ask` only ever sees holds. `Contract.facts_of_json` refuses facts with a field missing instead of guessing one.

Wrong: `Trunk.mark` takes the build as `Jx.t` and digs it back out, though `Trunk.result` already types it.

```ocaml
let mark (p : Project.t) event =
  let commit = Jx.str event "commit" and broke = Jx.bool ~default:true event "broke" in
```

How it is judged: a reviewer looks for `Jx.t` in a signature or a record of the `.mli` other than at the edge, `Jx.str`/`Jx.field` called outside the one function that parses a value, and `String.split_on_char` on output that has already been read once.

## 3. Pure core, thin shell

Decisions and transformations are pure functions, tested without processes, clocks or files. Talking to Git or the file system lives in one small shell for each resource, and the shell does nothing but talk. The caller reads the world, hands it to the pure function, and writes what the function decided.

Right: the lease takes the world as an argument and decides.

```ocaml
(** Pure: no processes and no Git. What the board and the trunk say is read by the caller and passed in. *)
val ask : now:float -> term_minutes:int -> seen -> holds:hold list -> card:string -> modules:string list -> verdict
```

Wrong: `Book.founding_of` reads the board's events and a README at a commit through Git in the same function that decides which commit closed the founding, so the decision cannot be tested without a repository.

How it is judged: a reviewer looks for `Git.`, `Proc.`, `Unix.` or `Sys.` inside a function that also decides, and for a `.mli` value that is not marked pure but has no reason to touch the world.

## 4. Failure is a result

A function that can fail returns `('a, string) result`, and `let*` carries it. No exception crosses a module boundary: catch it where it is raised and turn it into an `Error`. No failure is swallowed into an empty list, a default or a print. An error string says what was attempted and what came back.

Right: `Project.load` reads as the steps it takes, and each error says what was attempted.

```ocaml
let* root = Option.to_result ~none:("no .p8/schematic.json at or above " ^ dir) (Schematic.find_root dir) in
let* schematic, config = Schematic.load root in
```

Wrong: `Git.log` turns a Git that failed into an empty history, so a caller cannot tell "no commits" from "could not read".

```ocaml
let log dir rev =
  let r = git dir [ "log"; "--reverse"; log_format; rev ] in
  if r.code = 0 then parse_log r.out else []
```

How it is judged: a reviewer looks for `@raise` in a `.mli`, `invalid_arg`, `failwith`, `List.hd` or `Proc.read_file` reachable from an exported function, `if r.code = 0 then ... else []`, `ignore (Git.git ...)`, and `Result.to_option` that drops an error nobody reports.

## 5. Name it

A record, not a tuple, past two fields. Labelled arguments wherever two arguments share a type, so they cannot be swapped. `Map` and `Set` from the standard library for lookup by key, not association lists searched by hand.

Right: a hold is a record, and every string argument of `ask` is labelled.

```ocaml
type hold = { module_ : string; card : string; holder : string }
```

Wrong: `Faults.report` keeps each test as an anonymous triple, and every reader has to remember which `int` is which.

```ocaml
per_test : (string * int * int) list;  (** test id, faults caught, faults only this test caught *)
```

How it is judged: a reviewer looks for tuples of three or more in a type, two unlabelled arguments of one type side by side, and `List.assoc`, `List.mem_assoc` or `List.find_opt (fun (k, _) -> ...)` used as a table.

## 6. Small and documented

One module per folder. An `.mli` for every `.ml`, and every value it exports carries a doc comment that says what it does and whether it is pure. A file stays under 300 lines, a function under 40 lines and 10 branches. At the cap, split the module along the parts it already has.

Right: every value in `lease.mli` is documented, and the module says up front that it is pure.

Wrong: `stage.mli` exports `pass`, `fail`, `skip`, `skipped` and `word` with no word on any of them.

How it is judged: `p8 check` fails a file over 300 lines. A reviewer holds the rest: the function caps, the `.mli` beside each `.ml`, and a doc comment under every `val`.
