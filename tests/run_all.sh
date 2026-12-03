#!/usr/bin/env bash
# tests/run_all.sh : run every tests/test_*.lua and print a summary.   Linux/macOS only.
#   ./tests/run_all.sh              all tests, one line each (full output of failing tests is shown)
#   ./tests/run_all.sh -v           show every test's full output
#   ./tests/run_all.sh memory build only tests whose file name contains "memory" or "build"
# Runtime: $LUA if set, else luajit, else texlua, else lua.   Exit code: 0 = all passed, 1 = something failed.
cd "$(dirname "$0")/.." || exit 2          # tests expect to run from the Monolith folder

verbose=0; filters=()
for a in "$@"; do if [ "$a" = "-v" ]; then verbose=1; else filters+=("$a"); fi; done

LUA_BIN="${LUA:-}"
if [ -z "$LUA_BIN" ]; then
  for c in luajit texlua lua; do command -v "$c" >/dev/null 2>&1 && { LUA_BIN="$c"; break; }; done
fi
[ -n "$LUA_BIN" ] || { echo "no Lua runtime found (install luajit, or set LUA=/path/to/lua)"; exit 2; }

if [ -t 1 ]; then G=$'\e[32m'; R=$'\e[31m'; D=$'\e[2m'; N=$'\e[0m'; else G=; R=; D=; N=; fi
echo "runtime: $LUA_BIN ($(command -v "$LUA_BIN"))"; echo

pass=0; fail=0; failed=(); start=$SECONDS
for t in tests/test_*.lua; do
  name=$(basename "$t" .lua)
  if [ ${#filters[@]} -gt 0 ]; then
    hit=0; for f in "${filters[@]}"; do case "$name" in *"$f"*) hit=1;; esac; done
    [ $hit -eq 1 ] || continue
  fi
  t0=$SECONDS
  out=$(timeout 300 "$LUA_BIN" "$t" 2>&1); code=$?
  # a test fails on a non-zero exit, a line starting FAIL, or "N FAILED" (a few older tests only print, and never set an exit code)
  bad=0
  [ $code -ne 0 ] && bad=1
  printf '%s\n' "$out" | grep -qE '^FAIL|^[0-9]+ FAILED' && bad=1
  summary=$(printf '%s\n' "$out" | grep -E 'passed|ALL PASS|FAILED' | tail -1)
  [ -n "$summary" ] || summary=$(printf '%s\n' "$out" | tail -1 | cut -c1-80)
  if [ $bad -eq 0 ]; then
    pass=$((pass+1)); printf '%sPASS%s  %-34s %s%s (%ss)%s\n' "$G" "$N" "$name" "$D" "$summary" $((SECONDS-t0)) "$N"
    [ $verbose -eq 1 ] && printf '%s\n' "$out" | sed 's/^/      /'
  else
    fail=$((fail+1)); failed+=("$name"); printf '%sFAIL%s  %-34s %s (exit %s)\n' "$R" "$N" "$name" "$summary" "$code"
    printf '%s\n' "$out" | tail -40 | sed 's/^/      /'
  fi
done

echo; echo "$pass passed, $fail failed  ($((SECONDS-start))s)"
if [ $fail -gt 0 ]; then printf '%sfailed:%s %s\n' "$R" "$N" "${failed[*]}"; echo "rerun one with: ./tests/run_all.sh <name>"; exit 1; fi
