let variable = "P8_CLOCK"

let parse text =
  match float_of_string_opt (String.trim text) with
  | Some t when Float.is_finite t -> Ok t
  | Some _ | None -> Error (Printf.sprintf "a clock file holds seconds since the epoch, and this one holds %S" (String.trim text))

let read path =
  match In_channel.with_open_bin path In_channel.input_all with
  | text -> Result.map_error (fun e -> Printf.sprintf "%s names %s: %s" variable path e) (parse text)
  | exception Sys_error e -> Error (Printf.sprintf "%s names %s, which could not be read: %s" variable path e)

let now () = match Sys.getenv_opt variable with Some path when path <> "" -> read path | Some _ | None -> Ok (Unix.gettimeofday ())
