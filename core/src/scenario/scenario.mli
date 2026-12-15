(** One scenario of the catalogue, as its file under [core/scenarios/] says it: the scratch project the agents share,
    what each agent does and when, and what the decision this round builds expects at the end.

    The file is lines of words. [#] starts a comment. A text is a block from [text NAME] to a line [end], kept as it
    is written. Times are scenario seconds, or minutes with an [m]: [at 90], [at 25m].

    {v
    scenario S1 two agents, disjoint modules
    tier push
    modules store,orders
    card c-store store
    text store-v1
    def build() -> object:
        return object()
    end
    at 0 Ada claim c-store
    at 30 Ada write c-store demo/store/_impl/__init__.py store-v1
    at 40 Coor cut c-later store
    expect landed Ada 1
    v}

    Parsed here once, at the edge; everything after works on these types. *)

type killed = During_put | During_commit  (** which command a kill stops part way *)

type verb =
  | Cut of { card : string; surface : string list }
      (** p8 cut: the card drawn with this surface and opened on the board, as a coordinator cuts one. Its module is
          the first module of the surface and its title its id, as a [card] line of the header gives them. The header
          declares the cards a scenario starts from; this verb is the act of adding one while the run goes on. *)
  | Claim of string  (** p8 claim; asked again while it is refused *)
  | Extend of { card : string; module_ : string }  (** p8 claim --module; asked again while it is refused *)
  | Write of { card : string; path : string; text : string }
      (** open the file on the card if it is not open, and write the whole text into the scratch copy *)
  | Insert of { card : string; path : string; after : string; text : string }
      (** open the file if it is not open, and add the text after the first line of the scratch copy equal to [after],
          as an agent adds one entry to what its copy holds *)
  | Put of string
  | Commit of string
  | Done of string
  | Land  (** p8 follow, then a push of main to origin; done again while origin moved meanwhile *)
  | Follow  (** p8 follow: the clone takes in origin's main before it works *)
  | Sync
  | Step of { card : string; minutes : int }  (** p8 progress with a declared step of so many minutes *)
  | Flash of string  (** p8 progress on the card: a sign of life and nothing more *)
  | Hand_back of string
  | Need of string
  | Stop  (** the agent goes quiet for good: nothing it holds is given up by it *)
  | Kill of { during : killed; card : string; after_ms : int }
      (** start the command and kill it after so many milliseconds, as a machine that dies would *)
  | Offline  (** from here on the agent's commands do not reach origin ([P8_OFFLINE]) *)
  | Online
  | Rebase_trunk  (** origin's main is rewritten under everyone: its commits since the founding made again *)

type step = { at : float;  (** scenario seconds *) agent : string; verb : verb; line : int }

type card = { id : string; surface : string list }

type expectation =
  | Landed of { agent : string; commits : int }  (** at least this many of the agent's commits are on origin's main *)
  | Trunk_holds of { path : string; text : string }  (** origin's main holds the file with exactly this text *)
  | Trunk_green  (** the project's tests pass on origin's main at the end *)
  | Never_refused of string  (** the agent was never refused *)
  | Refused_at_most of { agent : string; times : int }
  | Blocked_at_most of { agent : string; seconds : float }
  | Redone_at_most of { agent : string; commits : int }
      (** at most this many of the agent's commits bought nothing: one it ran and did not get, one it recorded whose
          content never reached origin's main, or content it recorded a second time *)

type tier =
  | Push  (** run before every push, in parallel and on virtual time: the cheapest scenarios that guard the most *)
  | Trunk  (** run by every trunk build, with the push tier *)
  | Nightly  (** run nightly and for every release only, with the others; a scenario that names no tier *)

type clock =
  | Virtual  (** the run keeps a virtual now in P8_CLOCK and jumps over idle time *)
  | Real
      (** the machine's clock; for a scenario whose lease the core decides while the core does not read P8_CLOCK
          yet, with flow.lease_minutes scaled down instead *)

type derived = {
  path : string;  (** the derived file, from the project's root *)
  command : string;  (** the shell command, run at the project's root, that rebuilds it from its sources; read as words, so it holds no [#] and no run of spaces *)
}
(** A file never edited by hand and never leased: every landing rebuilds it. *)

type t = {
  id : string;
  title : string;
  tier : tier;  (** where it runs: before a push, on the trunk, or nightly *)
  clock : clock;
  modules : string list;  (** the modules of the scratch project *)
  arrows : (string * string) list;
  derived : derived list;  (** declared by a [derived <path> <command>] line, in the owning module's schematic entry *)
  settings : (string * string) list;  (** a setting's key and its value as JSON *)
  cards : card list;
  files : (string * string) list;  (** files committed with the founding: path and text *)
  steps : step list;  (** in the order written; each agent's steps run in that order *)
  expects : expectation list;
}

val parse : string -> (t, string) result
(** Pure. A scenario from its file's text. An error names the line and what is wrong with it. *)

val agents : t -> string list
(** Pure. Each agent once, in the order it first acts. *)

val claimed : verb -> string option
(** Pure. The card a claim asks for; none for every other verb. *)


val expectation_text : expectation -> string
(** Pure. An expectation in the words it is written with. *)
