(** The scenarios stage, [p8b scenarios]: runs the catalogue in [core/scenarios/] against the tool of this repository
    and writes the metrics of each scenario as JSON. Opt-in: a build runs it only with [--scenarios].

    [--set core] runs the core set, which every trunk build runs; [--set all], the default, the whole catalogue.
    [--only S1,S4] runs those. [--out DIR] says where the JSON goes, by default [<git dir>/p8/scenarios]. [--break NAME]
    breaks one invariant on purpose after each run, and the stage then passes only if that invariant is reported
    broken in every scenario run. A broken invariant fails the stage; every other number is a measurement. It
    registers itself and offers nothing else. *)
