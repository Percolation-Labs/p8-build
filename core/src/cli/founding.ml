(* The founding of a project: its first cards, brief to first building cards, each saying what to do and what closes it. *)

let rule =
  "One commit closes this step, and it changes a real file. The reasoning, what was read, the references and what was turned down go in the message of that commit, under its first line. Never an empty commit: a rebase drops it. Each statement the project must now keep is a line in the message: Clause: <ID>: <text>."

let cuts =
  "each p8 cut is a commit of its own, with the line Cut: <card>"

let cut_rule =
  "p8 cut draws the card in .p8/schematic.json, commits that one change and opens the card on the board. Edit nothing by hand and commit nothing else: the cuts are the work of this step."

let edit =
  "A file you write by hand is edited through the tool: p8 open <card> <path> --agent <you> says where its copy is, you edit the copy, and p8 put <card> --agent <you> puts it into the project. A file a p8 command writes needs neither."

let origin =
  "Give the project an origin now, so the founding can be delivered as its first pull request. A bare repository is an origin and no host is needed: git init --bare <folder>, then git remote add origin <folder or address>, git push origin main and p8 sync. Only this first push goes straight to main."

let deliver =
  [
    "Deliver the founding as the first pull request. Write a file with text under ## Context, ## Decision, ## Consequences and ## Alternatives rejected: the main decisions of the founding and what was turned down.";
    "p8 verify --agent <you>, then p8 pr founding --title \"ADR: the founding of <project>\" --body <file>. It pushes the branch pr/founding.";
    "A host merges the pull request by rebase. With no host, land it by plain Git in any other clone of the origin: git fetch origin, git checkout -B landing origin/pr/founding, git rebase origin/main, git push origin HEAD:main.";
    "p8 follow brings this folder in step with main.";
  ]

(* Each step: its name, its title, what to do and when it is done. *)
let brief =
  ( "brief",
    "Say what is being built, in the person's own words",
    [
      "Write what is being built as the first paragraph of README.md, in the words of the person who asked for it: what it is and who it is for. Keep README.md short. Leave the rest of it as it is.";
      origin;
    ],
    "anyone who opens README.md can say what the project is, so the settings can be chosen for it" )

let settings =
  ( "settings",
    "See our defaults and change the few settings you care about",
    [
      "p8 settings prints every setting with its default, what it means and what enforces it.";
      "Change one with: p8 set <key> <value>. It rewrites .p8/config.json. Change only what this team would do differently.";
      "If every default suits the project, say so as the second paragraph of README.md: \"Settings: the P8 Build defaults.\"";
    ],
    "p8 settings shows what this team chose, so the contracts are written under known rules" )

let soft_contracts =
  ( "soft-contracts",
    "Write what the project believes, the words it uses and what it looks like",
    [
      ".p8/contracts/philosophy.md is the philosophy of P8 Build, signed off. Read its section \"First\". Under \"## This project\" at its end, write what this project believes and what it refuses, as short statements an agent can decide from.";
      ".p8/contracts/language.md: one word for one thing. List the words the product uses and the words it never uses.";
      "If the product has a face, its design language (.p8/contracts/design/README.md) and its design specs (HTML mockups beside it) are sister contracts of the philosophy and are signed off with it. A mockup is the contract. If it has no face, say so there.";
      "Research feeds this step. What was read and what was turned down goes in the commit message.";
      "Replace each \"Not signed off.\" with \"Signed off by <person> on <date>.\" when the person agrees.";
      "A decision with nothing to commit is not a decision. Every decision changes a contract: a belief or a refusal here, the language, a setting, the schematic or an interface. There is no log of decisions, and Git keeps the reasons in the commit.";
    ],
    "an agent can decide from the three files without asking, so the modules can be drawn" )

let schematic =
  ( "schematic",
    "Draw the modules, the arrows between them and who owns each file",
    [
      "Decide the modules: the few parts the product is made of, each small enough for one agent.";
      "p8 init . --modules <a,b,c> adds them to .p8/schematic.json, each with its two folders and its contract stub, and gives the card 5-interfaces those modules. No pattern is written anywhere: every file has exactly one module.";
      "Add the arrows by hand in .p8/schematic.json: \"arrows\": [[\"orders\", \"store\"]] says orders may use store. Nothing may import across a missing arrow.";
      "p8 check must answer: schematic and code agree. Then p8 init with nothing after it, so the board follows the schematic.";
      "Commit with --leave-unowned: this commit is the schematic alone. The stubs init wrote belong to the next card.";
    ],
    "p8 who <path> names one module for every file, so each contract has a home" )

let interfaces =
  ( "interfaces",
    "Write the hard contracts: an interface, a fake and a contract test for each module",
    [
      "For each module, write <package>/<module>/interface.py: a typing.Protocol with the operations the module offers, typed, and the signature of build() in its docstring.";
      "Write a fake for each in fakes/, from the contract alone.";
      "Write tests/<module>/test_contract.py: each test's docstring starts with the id of the clause it tests. Use real() from tests/util.py, so a module that is not built yet is skipped, not failed.";
      "Each operation is one line in the commit message: Clause: <PREFIX>-<n>: <text>. The prefix of each module is in the schematic.";
    ],
    "an agent can build one module against the others' contracts and fakes, so the work can be cut into cards" )

let acceptance =
  ( "acceptance",
    "The person accepts the founding, by name",
    [
      "This is the one place where work stops for a person. Time spent here is what lets agents work alone afterwards and the project still come out the way the person wants. After it, agents never wait again.";
      "p8 init . --accept shows in one screen what is being accepted: the brief, each setting that differs from our default, the beliefs and refusals, the language, the modules and arrows, and the interfaces. The person reads it.";
      "If something is wrong, change that contract now and show the screen again. After acceptance a change costs cards.";
      "When the person agrees: p8 init . --accept \"<their name>\". It writes \"Signed off by <name> on <date>\" as the status of .p8/schematic.json and says it on the record. No card after this one can be claimed before that.";
    ],
    "the schematic names who signed it off and when, so the building cards can be cut and claimed" )

let first_cards =
  ( "first-cards",
    "Cut the first building cards from the schematic",
    [
      "Cut one card for each piece of work: p8 cut <card> --module <module> --title \"<what is true when it is done>\" --surface <module> --accept \"<what must be seen to close it>\" --agent <you>. The surface is the modules the card may change, comma separated. A card should take about flow.card_minutes.";
      "A card that can start only when another is done: add --after <other> to its cut, so it is drawn next to the card it follows, then p8 park <card> --on <other> --why \"<what it needs from it>\". The board shows it waiting, not as a fault, and says when to take it up. Cards on the same module need neither: the board queues them.";
      "p8 status --cards shows the cards you cut, open. Once this card is done agents take them: p8 claim <card> --agent <name>, build in <package>/<module>/_impl/__init__.py with a typed build(), through p8 open and p8 put, then p8 commit, p8 done. p8b build builds the trunk.";
    ],
    "p8 status --cards shows building cards that are open, and an agent can claim one" )

let steps = [ brief; settings; soft_contracts; schematic; interfaces; acceptance; first_cards ]

let sprintf = Printf.sprintf
let words = List.map (fun s -> `String s)

let replace_all ~sub by s =
  let n = String.length sub in
  let b = Buffer.create (String.length s) in
  let rec go i = if i > String.length s - n then Buffer.add_string b (String.sub s i (String.length s - i))
    else if String.sub s i n = sub then (Buffer.add_string b by; go (i + n)) else (Buffer.add_char b s.[i]; go (i + 1)) in
  go 0; Buffer.contents b

(* One founding card: worked like any card, claim, one commit, done; the last with p8 cut, which commits by itself. *)
let card n (name, title, todo, accept) =
  let cid = sprintf "%d-%s" n name and cutting = name = "first-cards" in
  let commit = sprintf "p8 commit %s --agent <you> -m \"<what is now true, in one line>\n\n<the reasoning>\nClause: <ID>: <text>\"" cid in
  let work = if cutting then todo else (replace_all ~sub:"<card>" cid edit :: todo) @ [ commit ] in
  let todo = (sprintf "p8 claim %s --agent <you>" cid :: work) @ (if name = "acceptance" then deliver else []) @ [ sprintf "p8 done %s --agent <you>" cid ] in
  `Assoc ([ ("id", `String cid); ("module", `String "project"); ("title", `String title);
            ("surface", `List [ `String (if name = "interfaces" then "contracts" else "project") ]); ("do", `List (words todo));
            ("rule", `String (if cutting then cut_rule else rule)); ("accept", `String ("Done when " ^ accept ^ ".")) ]
          @ if cutting then [ ("no_commit", `String cuts) ] else [])

let cards () = List.mapi (fun i s -> card (i + 1) s) steps

let ids cs = List.map (fun c -> Jx.str c "id") cs
let is_founding cs = ids cs = ids (cards ())
