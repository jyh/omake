#!/bin/bash
# build.sh <omake checkout> <null|system> <show.ml> <out dir>: link show.ml with omake's own channel code, unmodified.
# null: the thread modules of omake's Unix build; system: those of its Windows build.
# For a look without Windows: STUB=<C file> replaces lm_channel.c, OPEN=<Module> with its .ml beside show.ml is opened in lm_channel.ml.
set -e
O=$(cd "$1" && pwd); T=$2; S=$(cd "$(dirname "$3")" && pwd); D=$4; mkdir -p "$D"; cp "$S/show.ml" "$D/"
STUB=${STUB:-$O/src/clib/lm_channel.c}; cp "$STUB" "$D/chan_stubs.c"; [ -z "$OPEN" ] || cp "$S/$OPEN.ml" "$D/"; cd "$D"
for f in lm_printf lm_debug lm_list_util lm_map_sig lm_map lm_set_sig lm_set lm_int_set lm_thread_sig lm_thread_core lm_thread lm_string_util lm_index lm_hash lm_symbol lm_location lm_thread_pool lm_channel; do
  for e in ml mli; do
    s=$O/src/libmojave/$f.$e; [ $e = ml ] && case $f in lm_thread_core|lm_thread_pool) s=$O/src/libmojave/${f}_$T.ml;; esac
    if [ -f $s ]; then cp $s $f.$e; fi; done; done
INC="-I +unix -I +threads -w -a -g"; W=; case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) W="-ccopt -DWIN32";; esac
[ -z "$OPEN" ] || ocamlopt $INC -c $OPEN.ml
ocamlopt $INC $W -c chan_stubs.c
objs=
for f in $(ocamldep -sort lm_*.mli lm_*.ml | tr -d '\r'); do o=; [ -n "$OPEN" ] && [ $f = lm_channel.ml ] && o="-open $(echo ${OPEN:0:1} | tr a-z A-Z)${OPEN:1}"; ocamlopt $INC $o -c $f; case $f in *.ml) objs="$objs ${f%.ml}.cmx";; esac; done
ocamlopt $INC -o show.exe unix.cmxa threads.cmxa ${OPEN:+$OPEN.cmx} $objs show.ml chan_stubs.o* 
