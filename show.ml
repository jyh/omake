(* Five defects of src/libmojave/lm_channel.ml, each shown with omake's own code.
   usage: show <case>.  Every case prints what it expected and what it got. *)
module C = Lm_channel
let pf fmt = Printf.printf (fmt ^^ "\n%!")
let q s = if String.length s <= 24 then Printf.sprintf "%S" s
          else Printf.sprintf "%S... (%d bytes)" (String.sub s 0 12) (String.length s)
let err f = match f () with () -> "no error" | exception Unix.Unix_error (e, f, _) -> Unix.error_message e ^ " in " ^ f
let slurp f = let ic = open_in_bin f in let s = really_input_string ic (in_channel_length ic) in close_in ic; s
let verdict what expected got =
  pf "%s\n  expected %s\n  got      %s\n  %s" what (q expected) (q got) (if expected = got then "OK" else "WRONG")

(* read what is in the pipe now, on Unix *)
let drain r =
  let b = Bytes.create 1000000 in
  let rec go acc = match Unix.select [r] [] [] 0.0 with
    | [], _, _ -> acc
    | _ -> let n = Unix.read r b 0 (Bytes.length b) in if n = 0 then acc else go (acc ^ Bytes.sub_string b 0 n) in
  go ""

(* 1 (Unix). Output added while an earlier write is pending is lost. *)
let late () =
  let r, w = Unix.pipe () in
  Unix.set_nonblock w;
  (try while true do ignore (Unix.single_write w (Bytes.make 512 'x') 0 512) done with Unix.Unix_error _ -> ());
  let ch = C.create "pipe" C.PipeChannel C.OutChannel true (Some w) in
  C.output_string ch "abcdef";
  pf "flush into a full pipe: %s" (err (fun () -> C.flush ch));
  ignore (drain r);
  C.output_string ch "GHI";
  pf "the pipe is empty again; flush: %s" (err (fun () -> C.flush ch));
  verdict "output \"abcdef\", then \"GHI\"" "abcdefGHI" (drain r)

(* 2 (Unix; run under a file size limit of 1024 bytes). The written part of a failed write is written again. *)
let twice () =
  Sys.set_signal Sys.sigxfsz Sys.Signal_ignore;
  let fd = Unix.openfile "twice.out" [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC] 0o600 in
  let ch = C.create "twice.out" C.FileChannel C.OutChannel true (Some fd) in
  let data = String.init 1500 (fun i -> Char.chr (65 + i / 100)) in
  C.output_string ch data;
  pf "flush of 1500 bytes: %s" (err (fun () -> C.flush ch));
  let first = slurp "twice.out" in
  pf "the file has the first %d bytes" (String.length first);
  let r, w = Unix.pipe () in
  Unix.dup2 w fd;                         (* the same descriptor, now with room *)
  pf "flush again, with room: %s" (err (fun () -> C.flush ch));
  verdict "the second flush" (String.sub data 1024 476) (drain r)

let names l = "[" ^ String.concat "; " (List.map C.name l) ^ "]"
let select_w ch t =
  let t0 = Unix.gettimeofday () in
  let _, w, _ = C.select [] [ch] [] t in
  Printf.sprintf "%s after %.1f s" (names w) (Unix.gettimeofday () -. t0)
let pipe_chan () =
  let r, w = Unix.pipe () in
  let ch = C.create "pipe" C.PipeChannel C.OutChannel true (Some w) in
  let _, k, _, _ = C.info ch in
  if k <> C.PipeChannel then (print_endline "not a pipe here: this case needs Windows"; exit 3);
  r, ch
(* what any other blocking read or write of omake does: give the pool's lock to the threads for a moment *)
let let_threads_run () = Lm_thread_pool.blocking_section Thread.delay 0.3

(* 3 (Windows). select for writing on a pipe with buffered output: nothing is ever ready. *)
let hang limit =
  let _r, ch = pipe_chan () in
  C.output_string ch "hello";
  pf "an empty pipe with a reader, 5 bytes buffered; select for writing, limit %g s (negative: none)" limit;
  pf "  expected [pipe] at once\n  got      %s" (select_w ch limit)

(* 4 (Windows). The writer's error is dropped. The control is the same with the reader open. *)
let dropped reader_open =
  let r, ch = pipe_chan () in
  if not reader_open then Unix.close r;
  C.output_string ch "hello";
  pf "the reader is %s" (if reader_open then "open (control)" else "gone");
  for i = 1 to 5 do
    pf "  select %d: %s" i (select_w ch 0.3);
    let_threads_run ()
  done;
  pf "  flush: %s" (err (fun () -> C.flush ch))

(* 5 (Windows). A change of mode spoils the output. *)
let mode before after n =
  let fd = Unix.openfile "mode.out" [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC] 0o600 in
  let ch = C.create "mode.out" C.FileChannel C.OutChannel before (Some fd) in
  C.set_binary_mode ch after;
  let s = if n = 0 then "a\nbcd\ne" else String.make n 'a' in
  C.output_string ch s;
  let m b = if b then "binary" else "text" in
  let want = if after then s else String.concat "\r\n" (String.split_on_char '\n' s) in
  (match C.flush ch with
   | () -> Unix.close fd; verdict (Printf.sprintf "created %s, then set to %s" (m before) (m after)) want (slurp "mode.out")
   | exception e -> pf "created %s, then set to %s, %d bytes: %s\n  WRONG" (m before) (m after) n (Printexc.to_string e))

let () = if not Sys.win32 then Sys.set_signal Sys.sigpipe Sys.Signal_ignore
let () = match Sys.argv.(1) with
  | "late" -> late () | "twice" -> twice ()
  | "hang" -> hang 3.0 | "hang-forever" -> hang (-1.0)
  | "dropped" -> dropped true; dropped false
  | "mode" -> mode true true 0; mode false false 0; mode true false 0; mode false true 0; mode true false 3000
  | _ -> exit 2
