(* The commit beside the trunk, in a scratch repository: two made at once share nothing. *)
open P8core
open Support

let () =
  let root = Filename.temp_file "p8b-committing" "" in
  Sys.remove root;
  Proc.mkdir_p (Filename.concat root ".p8");
  Proc.write_file (Filename.concat root ".p8/schematic.json") schematic_text;
  let git args = match Proc.run "git" ([ "-C"; root; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args) with Ok o -> String.trim o.out | Error _ -> "" in
  ignore (git [ "init"; "-q" ]);
  ignore (git [ "add"; "-A" ]);
  ignore (git [ "commit"; "-qm"; "base" ]);
  let base = git [ "rev-parse"; "HEAD" ] in
  let p = match Project.load root with Ok p -> p | Error e -> failwith e in
  Proc.mkdir_p (Filename.concat p.git_dir "p8");
  List.iter (fun n -> Proc.write_file (Filename.concat root n) n) [ "ada"; "bo" ];
  let made = Filename.concat p.git_dir "made-" in
  let one who = match Unix.fork () with
    | 0 -> for i = 1 to 5 do Proc.write_file (made ^ who ^ string_of_int i) (Committing.built p ~agent:who ~message:who [ who ] base) done; Unix._exit 0
    | pid -> pid in
  List.iter (fun pid -> ignore (Unix.waitpid [] pid)) (List.map one [ "ada"; "bo" ]);
  let holds who i = git [ "diff"; "--name-only"; base; Proc.read_file (made ^ who ^ string_of_int i) ] = who in
  check "TXN-31 two commits made at once each hold their own files alone, and leave no index behind"
    (List.for_all (fun i -> holds "ada" i && holds "bo" i) [ 1; 2; 3; 4; 5 ]
    && not (Array.exists (fun f -> String.starts_with ~prefix:"index-" f) (Sys.readdir (Filename.concat p.git_dir "p8"))));
  finish ()
