type hold = { module_ : string; card : string; holder : string }

type seen = { events : Git.event list; flashes : Jx.t list; worked : (string * float) list; carried : string list }

type outcome = Handed_back | Closed

type verdict = Granted | Taken_over of (hold * outcome) list | Refused of (hold * float option) list

let holds (_ : Jx.t list) : hold list = failwith "Lease.holds: not built yet"

let last_heard (_ : seen) ~holder:(_ : string) ~card:(_ : string) : float option =
  failwith "Lease.last_heard: not built yet"

let closable (_ : seen) (_ : string) : bool = failwith "Lease.closable: not built yet"

let ask ~now:(_ : float) ~term_minutes:(_ : int) (_ : seen) ~holds:(_ : hold list) ~card:(_ : string)
    ~modules:(_ : string list) : verdict =
  failwith "Lease.ask: not built yet"
