(** Test redundancy, worked out from planted faults. Pure. A test earns its place by catching a fault
    that no other test catches. *)

type fault = { module_id : string; kind : string; line : int; killed_by : string list }

type report = {
  planted : int;
  caught : int;
  uncaught : fault list;
  per_test : (string * int * int) list;  (** test id, faults caught, faults only this test caught *)
  idle : string list;  (** tests that catch nothing of their own *)
}

val fault_of_json : Jx.t -> fault
val of_json : Jx.t -> string list * fault list
(** Reads [{"tests": [...], "faults": [...]}], the shape a pack answers with and the faults stage keeps. *)

val per_module : fault list -> (string * int * int) list
(** module, faults planted, faults caught, in order of first appearance. *)

val analyse : tests:string list -> fault list -> report
(** [tests] is every gating test the pack collected, so a test that catches no fault at all is still seen. *)

val lines : report -> string list
