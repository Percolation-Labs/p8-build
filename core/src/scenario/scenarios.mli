(** The scenarios stage, [p8b scenarios]: runs the catalogue in the project's [core/scenarios/] against the tool of
    this repository and writes the metrics of each scenario as JSON. A project with no catalogue skips it, so
    [p8b build] of the tool's own project runs the trunk set and the build of any other project does not.

    A scenario names its tier. [--set push] runs the push tier (S1, S2, S4, S5, S11), the set a push runs, in parallel
    and on virtual time; [--set trunk], the default, runs those and the trunk tier (S13), which every trunk build runs;
    [--set all] the whole catalogue, nightly and for every release.
    [--only S1,S4] runs those. [--jobs N] runs at most N at once (6 by default), each in a process and a world of its
    own, so a set takes as long as its slowest scenario. [--out DIR] says where the JSON goes, by default [<git dir>/p8/scenarios]. [--break NAME]
    breaks one invariant on purpose after each run, and the stage then passes only if that invariant is reported
    broken in every scenario run. A broken invariant fails the stage; every other number is a measurement. It
    registers itself and offers nothing else. *)
