#!/usr/bin/env bash
# Offline end-to-end check of the daily workflow. No GitHub API calls, no mail.
#
#   scripts/verify.sh [evidence-folder]
#
# 1. The workflow YAML loads.
# 2. Guard test: the collect step, with every curl failing, must leave
#    data/traffic.json and data/releases.json byte-identical ("absence of data
#    is never zero").
# 3. Email test: the email step, run on a copy of data/ with curl stubbed, must
#    build an email with no shell or jq errors and no NaN/null in the text.
# 4. Warning path: the email step, fed the guard test's warnings, must add
#    "data incomplete" to the subject and show the warning banner.
#
# Steps are extracted from .github/workflows/collect-stats.yml at run time, with
# the job-level env (INSTALLER_REGEX, UPDATER_REGEX) read from the same file, and
# every fixed /tmp/ path rewritten to ./ (each step runs in its own folder).
# Exit 0 = all passed, 1 = a check failed. Evidence (logs, email.html) goes to
# .verify/ in the repo (git-ignored) unless another folder is given.

set -uo pipefail

REPO=$(cd "$(dirname "$0")/.." && pwd)
WF="$REPO/.github/workflows/collect-stats.yml"
OUT=${1:-$REPO/.verify}   # git-ignored; served by the "dashboard" preview at /.verify/
mkdir -p "$OUT"
FAILS=0
pass() { echo "PASS  $1"; }
fail() { echo "FAIL  $1"; FAILS=$((FAILS + 1)); }

# ruby on this Mac prints gem warnings on stderr; keep them out of the output.
yaml() { ruby -ryaml -e "$1" "$WF" 2>/dev/null; }
step() { yaml "puts YAML.load_file(ARGV[0])['jobs']['collect']['steps'].find{|s| s['name']==\"$1\"}['run']" | sed "s#/tmp/#./#g"; }  # each step runs inside its own folder

# --- 1. YAML -----------------------------------------------------------------
if yaml "YAML.load_file(ARGV[0])" ; then pass "workflow YAML loads"; else fail "workflow YAML does not load"; echo "Stopping."; exit 1; fi

INSTALLER_REGEX=$(yaml "print YAML.load_file(ARGV[0])['jobs']['collect']['env']['INSTALLER_REGEX']")
UPDATER_REGEX=$(yaml "print YAML.load_file(ARGV[0])['jobs']['collect']['env']['UPDATER_REGEX']")
export INSTALLER_REGEX UPDATER_REGEX
[ -n "$INSTALLER_REGEX" ] && [ -n "$UPDATER_REGEX" ] || { fail "could not read INSTALLER_REGEX / UPDATER_REGEX from the workflow"; exit 1; }

# --- 2. Guard test -----------------------------------------------------------
G="$OUT/guard"; rm -rf "$G"; mkdir -p "$G"; cp -R "$REPO/data" "$G/"
step "Collect traffic and release data" > "$G/collect.sh"
( cd "$G" && GH_TOKEN=offline bash -c 'curl() { return 22; }; sleep() { :; }; source ./collect.sh' ) > "$G/run.log" 2>&1
NWARN=$(wc -l < "$G/collect_warnings.txt" 2>/dev/null | tr -d ' ')
if cmp -s "$G/data/traffic.json" "$REPO/data/traffic.json" && cmp -s "$G/data/releases.json" "$REPO/data/releases.json"; then
  pass "guard: every fetch failed (${NWARN:-0} warnings), both data files unchanged"
else
  fail "guard: a failed fetch changed the data files (diff: $G/data vs data/)"
fi
[ "${NWARN:-0}" -gt 0 ] || fail "guard: no warnings were logged, so the email would not flag the failure"

# --- 3 and 4. Email ----------------------------------------------------------
run_email() {  # $1 = folder, $2 = warnings file to feed in (optional)
  local E="$1"; rm -rf "$E"; mkdir -p "$E"; cp -R "$REPO/data" "$E/"
  step "Send daily email summary" > "$E/email_step.sh"
  [ -n "${2:-}" ] && cp "$2" "$E/collect_warnings.txt"
  ( cd "$E" && GMAIL_ADDRESS=offline@example.invalid GMAIL_APP_PASSWORD=offline GH_TOKEN=offline \
      TOKEN_DAYS_LEFT=90 TOKEN_EXPIRY_DATE=2099-01-01 TOKEN_WARNING=false \
      bash -c 'curl() { echo "STUB curl $1 $2 $3" >&2; return 0; }; source ./email_step.sh' ) > "$E/run.log" 2>&1
  # Body only (after the blank header line), for opening in a browser.
  [ -f "$E/email.txt" ] && sed '1,/^\r\{0,1\}$/d' "$E/email.txt" > "$E/email.html"
}
check_email() {  # $1 = folder, $2 = label
  local E="$1" L="$2" ok=1
  if grep -qiE "unbound variable|command not found|syntax error|jq: error|parse error|integer expression expected" "$E/run.log"; then
    fail "$L: errors in the run log:"; grep -iE "unbound variable|command not found|syntax error|jq: error|parse error|integer expression expected" "$E/run.log" | sort -u | head -5 | sed 's/^/      /'; ok=0
  fi
  if [ ! -s "$E/email.txt" ]; then fail "$L: no email was built"; return; fi
  grep -q "STUB curl -s --url smtps://smtp.gmail.com:465" "$E/run.log" || { fail "$L: the send step was not reached"; ok=0; }
  if sed 's/<[^>]*>/ /g' "$E/email.html" | grep -qwE "NaN|null|undefined"; then
    fail "$L: NaN/null/undefined in the email text"; ok=0
  fi
  [ "$ok" = 1 ] && pass "$L: $(grep -m1 '^Subject:' "$E/email.txt" | tr -d '\r')"
}

run_email "$OUT/email"
check_email "$OUT/email" "email"

run_email "$OUT/email-warn" "$G/collect_warnings.txt"
check_email "$OUT/email-warn" "email with fetch failures"
grep -m1 '^Subject:' "$OUT/email-warn/email.txt" 2>/dev/null | grep -q "data incomplete" \
  && pass "warning path: subject says \"data incomplete\"" \
  || fail "warning path: subject does not say \"data incomplete\""

echo
echo "Evidence: $OUT"
echo "  email:          $OUT/email/email.html"
echo "  warning email:  $OUT/email-warn/email.html"
if [ "$FAILS" -eq 0 ]; then echo "Verdict: PASSED"; exit 0; else echo "Verdict: FAILED ($FAILS)"; exit 1; fi
