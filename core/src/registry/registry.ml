type context = { project : Project.t; option : string -> string option; flag : string -> bool }

type entry = {
  name : string;
  after : string list;
  summary : string;
  options : (string * string * string) list;
  flags : (string * string) list;
  opt_in : bool;
  raw : string option;
  make : context -> Stage.t;
}

let table : (string, entry) Hashtbl.t = Hashtbl.create 16

let register e =
  if Hashtbl.mem table e.name then invalid_arg ("stage registered twice: " ^ e.name);
  Hashtbl.replace table e.name e

let find name = Hashtbl.find_opt table name
let clear () = Hashtbl.reset table
let by_name a b = String.compare a.name b.name

(* Repeatedly take, in name order, the stages whose predecessors are all placed. *)
let entries () =
  let all = List.sort by_name (Hashtbl.fold (fun _ e acc -> e :: acc) table []) in
  let missing e = List.filter (fun n -> not (Hashtbl.mem table n)) e.after in
  List.iter
    (fun e -> match missing e with [] -> () | n :: _ -> invalid_arg (e.name ^ " runs after " ^ n ^ ", which is not registered"))
    all;
  let rec place placed rest =
    if rest = [] then List.rev placed
    else
      let names = List.map (fun e -> e.name) placed in
      let ready, waiting = List.partition (fun e -> List.for_all (fun n -> List.mem n names) e.after) rest in
      if ready = [] then invalid_arg ("the stage order has a cycle among: " ^ String.concat ", " (List.map (fun e -> e.name) rest))
      else place (List.rev_append ready placed |> fun p -> p) waiting
  in
  place [] all
