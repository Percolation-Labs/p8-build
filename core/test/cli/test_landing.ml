(* The landing, in a scratch repository: every file whole or none, and the one lock p8b and the tool share. *)
open P8core
open Support

let () =
  let root = Filename.temp_file "p8b-landing" "" in
  Sys.remove root;
  Proc.mkdir_p (Filename.concat root ".p8");
  Proc.write_file (Filename.concat root ".p8/schematic.json") schematic_text;
  let git args = match Proc.run "git" ([ "-C"; root; "-c"; "user.name=t"; "-c"; "user.email=t@t" ] @ args) with Ok o -> String.trim o.out | Error _ -> "" in
  ignore (git [ "init"; "-q" ]);
  let blob text = match Proc.run ~stdin:text "git" [ "-C"; root; "hash-object"; "-w"; "--stdin" ] with Ok o -> String.trim o.out | Error _ -> "" in
  let p = match Project.load root with Ok p -> p | Error e -> failwith e in
  let at f = Filename.concat root f in
  Proc.write_file (at "old.txt") "old\n";
  let arrive path text mode = { Landing.path; blob = Option.map blob text; mode } in
  let landed = Landing.land_all p [ arrive "a/new.txt" (Some "new\n") 0o755; arrive "old.txt" None 0o644 ] in
  check "TXN-1 a set of files lands in one step: each arrives whole, a removed one leaves, and nothing is left beside them"
    (landed = Ok () && Proc.read_file (at "a/new.txt") = "new\n" && (Unix.stat (at "a/new.txt")).st_perm = 0o755
    && not (Sys.file_exists (at "old.txt")) && Sys.readdir (at "a") = [| "new.txt" |]);
  Proc.write_file (at "keep.txt") "kept\n";
  let failed = Landing.land_all p [ arrive "keep.txt" (Some "changed\n") 0o644; arrive "a" (Some "x\n") 0o644 ] in
  check "TXN-1 TXN-36 a set with one file that cannot take its place: every file moved goes back, the one that failed stays as it was, and nothing was put"
    (Result.is_error failed && Proc.read_file (at "keep.txt") = "kept\n" && Proc.read_file (at "a/new.txt") = "new\n"
    && String.starts_with ~prefix:"p8: nothing was put" (Result.fold ~ok:(fun () -> "") ~error:Fun.id failed));
  let held = Filename.concat p.git_dir "p8/landing.lock" in
  let probe = "import fcntl, sys; f = open(sys.argv[1], 'a+')\ntry: fcntl.lockf(f, fcntl.LOCK_EX | fcntl.LOCK_NB); print('free')\nexcept OSError: print('busy')" in
  let asked () = match Proc.run "python3" [ "-c"; probe; held ] with Ok o -> String.trim o.out | Error _ -> "" in
  check "TXN-35 landing.lock held by p8b stops the tool's lockf, and is free again after"
    (Landing.holding p "landing.lock" asked = "busy" && asked () = "free");
  finish ()
