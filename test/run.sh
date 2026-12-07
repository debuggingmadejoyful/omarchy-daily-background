#!/bin/bash
# Runs bin/omarchy-daily-background against test/server.py, a provider that
# misbehaves on purpose, and checks that every bad response is rejected and
# leaves nothing on disk, while good responses still work.
#
#   test/run.sh            run everything
#   test/run.sh -v         also show the fetcher's stderr
#
# Needs python3, curl, jq, file and ImageMagick (to make the valid test JPEG).

set -uo pipefail

here="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
bin="$here/../bin/omarchy-daily-background"
verbose=0
[[ ${1:-} == -v ]] && verbose=1

work=$(mktemp -d)
trap 'kill "$server_pid" 2>/dev/null; rm -rf "$work"' EXIT

magick -size 64x40 xc:'#3355aa' "$work/valid.jpg" || { echo "ImageMagick is needed to build the test image" >&2; exit 2; }

port_file="$work/port"
python3 "$here/server.py" "$work/valid.jpg" >"$port_file" 2>"$work/server.log" &
server_pid=$!
for _ in $(seq 1 50); do
  [[ -s $port_file ]] && break
  sleep 0.1
done
port=$(cat "$port_file")
[[ -n $port ]] || { echo "test server did not start" >&2; cat "$work/server.log" >&2; exit 2; }

# Small caps and short timeouts keep the oversized and stalled cases quick.
export OMARCHY_DAILY_BACKGROUND_JSON_MAX_BYTES=200000
export OMARCHY_DAILY_BACKGROUND_IMAGE_MAX_BYTES=300000
export OMARCHY_DAILY_BACKGROUND_TIMEOUT=3
export OMARCHY_DAILY_BACKGROUND_IMAGE_TIMEOUT=3

pass=0
fail=0

run_fetch() {
  # run_fetch <scenario> <provider> -> fetcher exit code; output in $out/$err
  local scenario="$1" provider="$2"
  export OMARCHY_DAILY_BACKGROUND_TEST_BASE="http://127.0.0.1:$port/$scenario"
  dir="$work/data/$scenario-$provider"
  out=$("$bin" fetch --source "$provider" --no-apply --no-link --dir "$dir" 2>"$work/err")
  rc=$?
  err=$(cat "$work/err")
  (( verbose )) && [[ -n $err ]] && echo "    stderr: $err"
  return $rc
}

leftovers() {
  find "$dir" -type f 2>/dev/null | wc -l
}

expect_ok() {
  local scenario="$1" provider="$2"
  local label="$scenario/$provider"
  if run_fetch "$scenario" "$provider" && [[ $(jq -r .title <<<"$out") == Test ]] && [[ -f $(jq -r .path <<<"$out") ]]; then
    echo "  ok    $label"
    pass=$((pass + 1))
  else
    echo "  FAIL  $label (expected success; rc=$rc) $err"
    fail=$((fail + 1))
  fi
}

expect_reject() {
  local scenario="$1" provider="$2"
  local label="$scenario/$provider" start elapsed
  start=$(date +%s)
  run_fetch "$scenario" "$provider"
  elapsed=$(( $(date +%s) - start ))
  if (( rc != 0 )) && (( $(leftovers) == 0 )); then
    echo "  ok    $label (rejected in ${elapsed}s)"
    pass=$((pass + 1))
  elif (( rc == 0 )); then
    echo "  FAIL  $label (accepted: $out)"
    fail=$((fail + 1))
  else
    echo "  FAIL  $label (rejected but left $(leftovers) file(s) in $dir)"
    fail=$((fail + 1))
  fi
}

echo "Good responses"
expect_ok ok bing
expect_ok ok wikimedia
expect_ok ok nasa

echo "Provider JSON"
expect_reject json-oversized bing
expect_reject json-stalled nasa
expect_reject json-gzip bing

echo "Image transfer"
expect_reject image-oversized-length nasa
expect_reject image-oversized-chunked bing
expect_reject image-stalled wikimedia
expect_reject image-gzip nasa
expect_reject image-redirect bing
expect_reject image-bad-host wikimedia

echo "Image content"
expect_reject image-huge-dims nasa
expect_reject image-not-image bing

echo "Hostile image URLs"
for scenario in url-newline-output url-newline-output-bare url-newline-url url-crlf-output url-quote-output url-backslash url-tab url-space-next url-userinfo; do
  for provider in bing wikimedia nasa; do
    expect_reject "$scenario" "$provider"
  done
done
if compgen -G "$work/pwned*" >/dev/null; then
  echo "  FAIL  an injected output directive wrote $(compgen -G "$work/pwned*" | tr '\n' ' ')"; fail=$((fail + 1))
else
  echo "  ok    no injected output directive took effect"; pass=$((pass + 1))
fi
if [[ -s $work/injected-hits ]]; then
  echo "  FAIL  an injected URL was requested: $(tr '\n' ' ' <"$work/injected-hits")"; fail=$((fail + 1))
else
  echo "  ok    no injected URL was requested"; pass=$((pass + 1))
fi

echo "Credential secrecy"
# While a NASA fetch is stalled mid-request, no process on the machine that
# we can inspect may show the key in its argv or environment: not the helper,
# not curl. The pattern is passed to grep through a file so grep's own argv
# does not trip the check.
export OMARCHY_DAILY_BACKGROUND_TEST_BASE="http://127.0.0.1:$port/image-stalled"
dir="$work/data/secrecy"
secret="TESTSECRET9f3c2e7d$RANDOM"
printf '%s\n' "$secret" >"$work/secret.txt"
( printf '%s\n' "$secret" | "$bin" fetch --source nasa --nasa-key-stdin --no-apply --no-link --dir "$dir" >/dev/null 2>&1 ) &
secrecy_pid=$!
sleep 1.5
leaks=$(grep -laf "$work/secret.txt" /proc/[0-9]*/cmdline /proc/[0-9]*/environ 2>/dev/null | grep -v "^/proc/$$/" || true)
wait "$secrecy_pid" || true
if [[ -z $leaks ]]; then
  echo "  ok    key absent from every readable argv and environment"; pass=$((pass + 1))
else
  echo "  FAIL  key visible in: $leaks"; fail=$((fail + 1))
fi
if "$bin" fetch --source nasa --nasa-key "$secret" --no-apply --dir "$dir" >/dev/null 2>&1; then
  echo "  FAIL  --nasa-key on argv was accepted"; fail=$((fail + 1))
else
  echo "  ok    --nasa-key on argv refused"; pass=$((pass + 1))
fi

echo "URL allowlist (no server involved)"
export OMARCHY_DAILY_BACKGROUND_TEST_BASE=""
dir="$work/data/allowlist"
if "$bin" fetch --source bing --no-apply --no-link --dir "$dir" --date 1999-01-01 2>/dev/null; then
  echo "  FAIL  a 27-year-old Bing date was accepted"; fail=$((fail + 1))
else
  echo "  ok    out-of-range Bing date refused"; pass=$((pass + 1))
fi

echo
echo "$pass passed, $fail failed"
(( fail == 0 ))
