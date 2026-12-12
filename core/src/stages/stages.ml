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
