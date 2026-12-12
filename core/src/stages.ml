let ( let* ) = Result.bind
let pack_option = ("pack", "use this language pack")

let ask (c : Registry.context) verb =
  let p = c.project in
  let* dir = Option.to_result ~none:"no packs folder found. Set P8_PACKS." (Pack.packs_dir ()) in
  let name = match c.option "pack" with Some n -> Some n | None -> p.config.pack in
  let* pack = Pack.choose ?name (Pack.installed dir) ~source_dir:(Filename.concat p.root p.schematic.package) in
  Pack.call pack ~verb (Pack.request ~verb ~root:p.root ~repo:p.repo p.schematic p.config)

let with_pack c verb f = match ask c verb with Error e -> Stage.fail e | Ok j -> f j

let keep file j =
  Proc.mkdir_p (Filename.dirname file);
  Proc.write_file file (Jx.to_line j ^ "\n")

let opt_in (e : Registry.entry) = List.mem_assoc e.name e.flags

let gates c =
  List.filter (fun (s : Stage.t) -> s.gates) (List.map (fun (e : Registry.entry) -> e.make c) (Registry.entries ()))

(* check and test only ask the pack and judge its answer, and they register from here. Every other stage has a file. *)
let check c _ =
  with_pack c "check" (fun j ->
      let problems = List.map (fun x -> Jx.str x "message") (Jx.list j "problems") in
      if Jx.bool j "ok" && problems = [] then Stage.pass "schematic and code agree"
      else Stage.fail ~detail:problems (Printf.sprintf "%d problems" (List.length problems)))

let test c _ =
  with_pack c "test" (fun j ->
      let n k = Option.value (Jx.int_opt j k) ~default:0 in
      let summary = Printf.sprintf "%d passed, %d failed, %d skipped" (n "passed") (n "failed" + n "errors") (n "skipped") in
      if Jx.bool j "ok" then Stage.pass summary else Stage.fail ~detail:(Jx.strings j "failures" @ Jx.strings j "tail") summary)

let () =
  Registry.register
    { name = "check"; after = [];
      summary = "schematic against code: arrows, interfaces, test cap, quality limits (language pack)";
      options = [ pack_option ]; flags = []; make = (fun c -> { Stage.name = "check"; gates = true; run = check c }) };
  Registry.register
    { name = "test"; after = [ "check" ]; summary = "run the tests (language pack)"; options = [ pack_option ]; flags = [];
      make = (fun c -> { Stage.name = "test"; gates = true; run = test c }) }
