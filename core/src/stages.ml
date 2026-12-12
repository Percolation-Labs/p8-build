let ( let* ) = Result.bind
let pack_option = ("pack", "use this language pack")

let pack (c : Registry.context) =
  let p = c.project in
  let* dir = Option.to_result ~none:"no packs folder found. Set P8_PACKS." (Pack.packs_dir ()) in
  let name = match c.option "pack" with Some n -> Some n | None -> p.config.pack in
  Pack.choose ?name (Pack.installed dir) ~source_dir:(Filename.concat p.root p.schematic.package)

let with_pack (c : Registry.context) verb f =
  let p = c.project in
  let answer = Result.bind (pack c) (fun pack -> Pack.call pack ~verb (Pack.request ~verb ~root:p.root ~repo:p.repo p.schematic p.config)) in
  match answer with Error e -> Stage.fail e | Ok j -> f j

let keep file j =
  Proc.mkdir_p (Filename.dirname file);
  Proc.write_file file (Jx.to_line j ^ "\n")

let opt_in (e : Registry.entry) = List.mem_assoc e.name e.flags

let gates c =
  List.filter (fun (s : Stage.t) -> s.gates) (List.map (fun (e : Registry.entry) -> e.make c) (Registry.entries ()))

(* check and test register from here. The pack reports facts and runs the tests; the rules of the check are judged
   in Contract, once for every language. *)
let check c _ = match pack c with Error e -> Stage.fail e | Ok pack -> Contract.check c.project pack

let test c _ =
  with_pack c "test" (fun j ->
      let n k = Option.value (Jx.int_opt j k) ~default:0 in
      let summary = Printf.sprintf "%d passed, %d failed, %d skipped" (n "passed") (n "failed" + n "errors") (n "skipped") in
      if Jx.bool j "ok" then Stage.pass summary else Stage.fail ~detail:(Jx.strings j "failures" @ Jx.strings j "tail") summary)

let () =
  Registry.register
    { name = "check"; after = [];
      summary = "schematic against code: arrows, interfaces, test cap, quality limits (judged here, from facts the pack reports)";
      options = [ pack_option ]; flags = []; make = (fun c -> { Stage.name = "check"; gates = true; run = check c }) };
  Registry.register
    { name = "test"; after = [ "check" ]; summary = "run the tests (language pack)"; options = [ pack_option ]; flags = [];
      make = (fun c -> { Stage.name = "test"; gates = true; run = test c }) }
