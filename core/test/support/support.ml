(* What every test program of the core shares: one way to check, one way to end, one schematic. *)
let failures = ref 0

let check name ok =
  if not ok then begin
    incr failures;
    print_endline ("FAIL " ^ name)
  end
  else print_endline ("ok   " ^ name)

let finish () = if !failures > 0 then (Printf.printf "%d failed\n" !failures; exit 1)

let has sub text =
  let n = String.length sub in
  let rec go i = i + n <= String.length text && (String.sub text i n = sub || go (i + 1)) in
  go 0

(* One small schematic that the tests of several modules read. *)
let schematic_text =
  {|{"name": "shop", "package": "shop",
     "modules": [{"id": "store", "name": "Store", "layer": "utility", "tier": "data", "prefix": "STO"},
                 {"id": "stock", "name": "Stock", "layer": "domain", "tier": null, "prefix": "STK"}],
     "arrows": [["stock", "store"]],
     "cards": [{"id": "stock", "module": "stock", "title": "Build stock", "box": ["shop/stock/_impl/*"]}]}|}
