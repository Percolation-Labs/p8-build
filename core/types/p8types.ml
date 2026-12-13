let read path = In_channel.with_open_bin path In_channel.input_all

let () =
  match Sys.argv with
  | [| _; target; path |] -> (
      match Idl.parse (read path) with
      | Error e -> prerr_endline (Printf.sprintf "p8types: %s: %s" path e); exit 1
      | Ok defs -> (
          match target with
          | "ocaml-ml" -> print_string (To_ocaml.ml defs)
          | "ocaml-mli" -> print_string (To_ocaml.mli defs)
          | "python" -> print_string (To_python.source ~from:path defs)
          | other -> prerr_endline ("p8types: no target " ^ other ^ "; the targets are ocaml-ml, ocaml-mli and python"); exit 2))
  | _ -> prerr_endline "usage: p8types ocaml-ml|ocaml-mli|python FILE"; exit 2
