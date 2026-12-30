# Sourced by guest.sh. Also exercised offline with synthetic commands only.
run() {
  local name="$1"; shift
  local started rc tee_rc
  local -a codes
  started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  set +e
  (set -euo pipefail; set -x; "$@") 2>&1 | tee "$evidence/logs/$name.log"
  codes=("${PIPESTATUS[@]}")
  set -e
  rc="${codes[0]}"; tee_rc="${codes[1]}"
  printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$started" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$rc" "$tee_rc" >> "$evidence/stages.tsv"
  if [[ "$rc" != 0 ]]; then return "$rc"; fi
  return "$tee_rc"
}
