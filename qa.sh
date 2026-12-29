#!/bin/zsh
# qa.sh — tier-2 ON-MACHINE QA scenarios (see AGENTS.md; tier-1 scenarios ride `macrec selftest`).
#
# These exercise the integrations the in-process suite cannot: real launchd, the real claude CLI and
# its credentials, the real installed binary. Run before an install/PR that touches the digest, audio,
# or install paths — and always pre-release.
#
#   ./qa.sh            run all scenarios
#   ./qa.sh s1 s3      run selected scenarios
#
# A missing precondition SKIPs loudly (never counts as PASS); any FAIL exits non-zero with the evidence
# (the redirected output file — the "Not logged in" incident hid its reason inside one for three days).
set -u

PASS=0; FAIL=0; SKIP=0
pass() { print -r -- "  ✅ $1"; PASS=$((PASS+1)) }
fail() { print -r -- "  ❌ $1"; FAIL=$((FAIL+1)) }
skip() { print -r -- "  ⏭️  SKIP: $1"; SKIP=$((SKIP+1)) }

SCRATCH=$(mktemp -d /tmp/macrec-qa.XXXXXX)
QA_LABEL="com.ikhoon.macrec.qa-digest"
cleanup() {
  launchctl bootout "gui/$(id -u)/$QA_LABEL" 2>/dev/null || true
  rm -rf "$SCRATCH"
}
trap cleanup EXIT

# The claude token, the way the app resolves it (DailyDigest.swift): the explicit Settings token from
# the 0600 credentials file, else the CLI's own current token harvested from its Keychain item.
claude_token() {
  local cred="$HOME/Library/Application Support/macrec/credentials.json"
  if [[ -f "$cred" ]]; then
    local t
    t=$(python3 -c "import json;print(json.load(open('$cred')).get('claude',''))" 2>/dev/null)
    [[ -n "$t" ]] && { print -r -- "$t"; return }
  fi
  security find-generic-password -s "Claude Code-credentials" -w 2>/dev/null | python3 -c '
import json, sys, time
try:
    d = json.load(sys.stdin); o = d.get("claudeAiOauth", d)
    tok = o.get("accessToken", ""); exp = o.get("expiresAt", 0)
    print(tok if tok and (not exp or time.time() * 1000 < exp) else "")
except Exception:
    print("")'
}

# ---- s1 — launchd claude auth (guards the "Not logged in under launchd" incident) -------------------
s1() {
  print -r -- "s1: digest-shaped claude run under REAL launchd"
  local token; token=$(claude_token)
  if [[ -z "$token" ]]; then skip "no claude token (credentials.json or CLI keychain)"; return; fi
  print -r -- 'project kickoff: decided to ship v2' > "$SCRATCH/in.md"   # mock fixture only
  # Mirrors dailyDigestInvocation's shape: redirect to .partial, promote on success — so file-exists ≡ exit-0.
  cat > "$SCRATCH/qa.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$QA_LABEL</string>
  <key>ProgramArguments</key><array>
    <string>/bin/zsh</string><string>-lc</string>
    <string>cat "$SCRATCH/in.md" | claude -p 'Reply with the single word OK' > "$SCRATCH/out.partial" 2>"$SCRATCH/qa.err" &amp;&amp; mv "$SCRATCH/out.partial" "$SCRATCH/out"</string>
  </array>
  <key>EnvironmentVariables</key><dict>
    <key>CLAUDE_CODE_OAUTH_TOKEN</key><string>$token</string>
    <key>PATH</key><string>/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$HOME/bin:/usr/bin:/bin</string>
  </dict>
  <key>RunAtLoad</key><true/>
</dict></plist>
PLIST
  launchctl bootout "gui/$(id -u)/$QA_LABEL" 2>/dev/null || true
  if ! launchctl bootstrap "gui/$(id -u)" "$SCRATCH/qa.plist"; then fail "s1: launchctl bootstrap failed"; return; fi
  # RunAtLoad does NOT fire when bootstrapping from a non-login shell context (verified with a
  # trivial echo job: bootstrap alone never spawned it, kickstart ran it instantly) — so kick
  # explicitly instead of waiting 120 s for a launch that never comes.
  launchctl kickstart "gui/$(id -u)/$QA_LABEL" 2>/dev/null || true
  local waited=0
  while [[ ! -s "$SCRATCH/out" && $waited -lt 120 ]]; do sleep 3; waited=$((waited+3)); done
  launchctl bootout "gui/$(id -u)/$QA_LABEL" 2>/dev/null || true
  if [[ -s "$SCRATCH/out" ]]; then
    pass "s1: claude authenticated under launchd (out: $(head -c 60 "$SCRATCH/out" | tr -d '\n'))"
  else
    fail "s1: no output after ${waited}s — reason follows"
    [[ -f "$SCRATCH/out.partial" ]] && { print -r -- "  --- out.partial:"; head -5 "$SCRATCH/out.partial" | sed 's/^/      /' }
    [[ -f "$SCRATCH/qa.err" ]] && { print -r -- "  --- stderr:"; head -5 "$SCRATCH/qa.err" | sed 's/^/      /' }
  fi
}

# ---- s2 — summary-shaped claude run (the seam the Library Re-run and the engine auto-summary share) --
s2() {
  print -r -- "s2: summary-shaped claude run through the runner invocation shape (login shell, real CLI)"
  local token; token=$(claude_token)
  if [[ -z "$token" ]]; then skip "no claude token (credentials.json or CLI keychain)"; return; fi
  print -r -- '[10:00:05] Me: project kickoff begins' > "$SCRATCH/t.md"   # mock fixture only
  local stem="2026-03-02-1000-project-kickoff"
  local out="$SCRATCH/sum/$stem.md"
  # Mirrors postProcessInvocation(.summary, .claude) + titledPromoteTail in shape: mkdir -p, stdin
  # redirect, .partial → titled promote → rm. The Library Re-run button and the engine's automatic
  # run both execute exactly this command via runPostProcessCommand (zsh -lc + the token env).
  local cmd="mkdir -p '$SCRATCH/sum' && claude -p 'Reply with the single word OK' < '$SCRATCH/t.md' > '$out.partial' && { printf '# %s\n\n' '$stem'; cat '$out.partial'; } > '$out.partial2' && mv '$out.partial2' '$out' && rm -f '$out.partial'"
  if CLAUDE_CODE_OAUTH_TOKEN="$token" PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$HOME/bin:$PATH" \
     /bin/zsh -lc "$cmd" > "$SCRATCH/s2.log" 2>&1; then
    local head1; head1=$(head -1 "$out" 2>/dev/null)
    if [[ "$head1" == "# $stem" && ! -f "$out.partial" && -s "$out" ]]; then
      pass "s2: promote contract held (H1 title, partial reaped, body: $(sed -n '3p' "$out" | head -c 40 | tr -d '\n'))"
    else
      fail "s2: output malformed — head1='$head1' partial-left=$([[ -f "$out.partial" ]] && echo yes || echo no)"
    fi
  else
    fail "s2: runner exited non-zero — reason follows (the .partial keeps the runner's words)"
    [[ -f "$out.partial" ]] && head -3 "$out.partial" | sed 's/^/      /'
    head -3 "$SCRATCH/s2.log" | sed 's/^/      /'
  fi
}

# ---- s3 — keychain-prompt-free (guards the per-rebuild "allow access" storm) ------------------------
s3() {
  print -r -- "s3: credentials store is file-backed — the binary cannot prompt (static+state checks)"
  local bin="/Applications/macrec.app/Contents/MacOS/macrec"
  if [[ ! -x "$bin" ]]; then skip "macrec.app not installed"; return; fi
  # The app must not link any SecItem READ/WRITE — a read is an authorization check the OS may turn
  # into a prompt. SecItemDelete alone is tolerated (the optional legacy-item purge helper).
  local syms; syms=$(nm -mu "$bin" 2>/dev/null | grep -oE '_SecItem[A-Za-z]+' | sort -u | grep -v '^_SecItemDelete$' || true)
  if [[ -z "$syms" ]]; then pass "s3: no SecItem read/write symbols in the binary"
  else fail "s3: keychain symbols present: ${syms//$'\n'/ }"; fi
  local cred="$HOME/Library/Application Support/macrec/credentials.json"
  if [[ -f "$cred" ]]; then
    local mode; mode=$(stat -f '%Lp' "$cred")
    [[ "$mode" == "600" ]] && pass "s3: credentials.json is 0600" || fail "s3: credentials.json mode is $mode (want 600)"
  else
    skip "s3: no credentials.json yet (created on first key save)"
  fi
  print -r -- "  (static+state checks — an observed zero-prompt run still needs a human eye)"
}

# ---- s4 — eval runner end-to-end (real binary, real shell engines, tiny generated corpus) ----------
s4() {
  print -r -- "s4: macrec eval — corpus discovery, template engines, CER + RTF report"
  local bin=".build/debug/macrec"
  [[ -x "$bin" ]] || bin="/Applications/macrec.app/Contents/MacOS/macrec"
  if [[ ! -x "$bin" ]]; then skip "s4: no macrec binary (swift build first)"; return; fi
  local dir="$SCRATCH/eval"
  mkdir -p "$dir"
  # A 1-second silent 16 kHz wav is enough — the ENGINES are stubs; s4 proves the harness plumbing.
  python3 - "$dir/clip.ko.wav" <<'PY'
import struct, sys
n = 16000
with open(sys.argv[1], 'wb') as f:
    f.write(b'RIFF' + struct.pack('<I', 36 + n*2) + b'WAVEfmt ' + struct.pack('<IHHIIHH', 16, 1, 1, 16000, 32000, 2, 16))
    f.write(b'data' + struct.pack('<I', n*2) + b'\x00' * (n*2))
PY
  print -r -- "회의 시작하겠습니다" > "$dir/clip.ko.txt"
  local out
  out=$("$bin" eval "$dir" \
        --engine 'perfect=echo 회의 시작하겠습니다 # {wav}' \
        --engine 'wrong=echo 전부 틀린 답변입니다 # {wav}' 2>&1)
  # Anchored + discriminating (review finding): the perfect ROW must read 0.0% AND the wrong
  # row must NOT — a scorer that collapses everything to zero must turn this red.
  if print -r -- "$out" | grep -qE 'perfect[^0-9]*0\.0%' \
     && ! print -r -- "$out" | grep -qE 'wrong[^0-9]*0\.0%' \
     && print -r -- "$out" | grep -qE "RTF" && [[ -s "$dir/out/clip.ko.perfect.txt" ]]; then
    pass "s4: eval scored perfect=0.0%, wrong>0%, and dumped hypotheses"
  else
    fail "s4: eval output unexpected — $(print -r -- "$out" | head -3 | tr '\n' ' ')"
  fi
}

# ---- s5 — retention sweep end-to-end (real binary, real afconvert, backdated tiers) ----------------
s5() {
  print -r -- "s5: macrec sweep — wav→m4a archival and expiry on a backdated fixture library"
  local bin=".build/debug/macrec"
  [[ -x "$bin" ]] || bin="/Applications/macrec.app/Contents/MacOS/macrec"
  if [[ ! -x "$bin" ]]; then skip "s5: no macrec binary (swift build first)"; return; fi
  local lib="$SCRATCH/audio/2026-03"
  mkdir -p "$lib"
  # Three tiers: fresh (stays wav), old (archives to m4a), ancient (expires entirely).
  python3 - "$lib/2026-03-20-1000-fresh.wav" "$lib/2026-03-10-1000-old.wav" "$lib/2026-03-01-1000-ancient.wav" <<'PY'
import math, struct, sys
for p in sys.argv[1:]:
    n = 16000
    with open(p, 'wb') as f:
        f.write(b'RIFF' + struct.pack('<I', 36 + n*2) + b'WAVEfmt ' + struct.pack('<IHHIIHH', 16, 1, 1, 16000, 32000, 2, 16))
        f.write(b'data' + struct.pack('<I', n*2))
        f.write(b''.join(struct.pack('<h', int(9000*math.sin(i*0.13))) for i in range(n)))
PY
  touch -t "$(date -v-2d +%Y%m%d%H%M)" "$lib/2026-03-20-1000-fresh.wav"
  touch -t "$(date -v-10d +%Y%m%d%H%M)" "$lib/2026-03-10-1000-old.wav"
  touch -t "$(date -v-40d +%Y%m%d%H%M)" "$lib/2026-03-01-1000-ancient.wav"
  "$bin" sweep --audio-dir "$SCRATCH/audio" --raw-days 7 --keep-days 30 > "$SCRATCH/s5.log" 2>&1
  local ok=1
  [[ -f "$lib/2026-03-20-1000-fresh.wav" && ! -f "$lib/2026-03-20-1000-fresh.m4a" ]] || { ok=0; print -r -- "  fresh tier wrong (archived early or vanished)"; }
  [[ -f "$lib/2026-03-10-1000-old.m4a" && ! -f "$lib/2026-03-10-1000-old.wav" ]] || { ok=0; print -r -- "  old wav not archived to m4a"; }
  [[ ! -f "$lib/2026-03-01-1000-ancient.wav" && ! -f "$lib/2026-03-01-1000-ancient.m4a" ]] || { ok=0; print -r -- "  ancient file survived expiry"; }
  if [[ $ok -eq 1 ]]; then
    pass "s5: tiers held — fresh kept, old archived, ancient expired"
  else
    fail "s5: retention tiers wrong — sweep log follows"
    head -5 "$SCRATCH/s5.log" | sed 's/^/      /'
  fi
}

# ---- s6 — structured daily-log extraction (real claude, the JSON-sidecar runner seam) --------------
s6() {
  print -r -- "s6: structured JSON sidecar — real claude distills a digest into valid schema JSON"
  local token; token=$(claude_token)
  if [[ -z "$token" ]]; then skip "no claude token (credentials.json or CLI keychain)"; return; fi
  # A tiny fixture digest (mock content only). The prompt shape mirrors structuredDigestInvocation.
  print -r -- "# 2026-03-02\n\n## Decisions\n- Ship increment one first.\n\n## Action items\n- [ ] draft the plan — alex\n" > "$SCRATCH/digest.md"
  local prompt='From this daily digest, extract a structured record. Output ONLY minified JSON (no markdown, no code fence, no prose) with EXACTLY these keys: {"date":"2026-03-02","meetings":[],"decisions":[{"text":"","meeting":""}],"actionItems":[{"text":"","owner":"","due":"","done":false}],"entities":[{"name":"","kind":""}]}. Omit optional string fields when unknown; keep arrays empty if there is nothing.'
  cat "$SCRATCH/digest.md" | CLAUDE_CODE_OAUTH_TOKEN="$token" PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH" \
    /bin/zsh -lc "claude -p '$prompt'" > "$SCRATCH/struct.json" 2>"$SCRATCH/struct.err"
  # Validate the way the app does: strip an optional fence, parse, require date + array-typed collections.
  if python3 - "$SCRATCH/struct.json" <<'PY'
import json, sys, re
raw = open(sys.argv[1]).read().strip()
raw = re.sub(r'^```json|^```|```$', '', raw, flags=re.M).strip()
try: d = json.loads(raw)
except Exception as e: print("parse-fail", e); sys.exit(1)
ok = isinstance(d, dict) and isinstance(d.get("date"), str) \
     and all(not (k in d) or isinstance(d[k], list) for k in ("meetings","decisions","actionItems","entities"))
sys.exit(0 if ok else 2)
PY
  then
    pass "s6: claude produced schema-valid structured JSON ($(head -c 60 "$SCRATCH/struct.json" | tr -d '\n'))"
  else
    fail "s6: structured JSON invalid — reply follows"
    head -3 "$SCRATCH/struct.json" | sed 's/^/      /'
    head -2 "$SCRATCH/struct.err" | sed 's/^/      /'
  fi
}

# ---- s7 — recorder silent-outage detection on the REAL binary + REAL system uptime (#27) -----------
s7() {
  print -r -- "s7: outage-check — the real binary reads the real system uptime and decides an 18h gap"
  local bin=".build/debug/macrec"
  [[ -x "$bin" ]] || bin="/Applications/macrec.app/Contents/MacOS/macrec"
  if [[ ! -x "$bin" ]]; then skip "s7: no macrec binary (swift build first)"; return; fi
  # The detector calls an 18h gap benign if the mac REBOOTED during it (uptime < gap) — so a real
  # outage can only be proven when the mac has been up longer than the gap we inject. Read boot time
  # and pick a gap safely under it; if the mac just booted, SKIP loudly (never a false PASS).
  local uptime; uptime=$("$bin" outage-check --heartbeat-ago 1 | sed -nE 's/.*uptime=([0-9]+).*/\1/p')
  if [[ -z "$uptime" || "$uptime" -lt 5400 ]]; then skip "s7: mac up only ${uptime:-?}s (<90m) — can't out-span a real gap"; return; fi
  # A gap the mac was awake across → a real outage; a 1-second gap → benign. Both on the real uptime.
  local big small
  big=$("$bin" outage-check --heartbeat-ago 3600 | sed -nE 's/.*outage=([a-z0-9]+).*/\1/p')
  small=$("$bin" outage-check --heartbeat-ago 1 | sed -nE 's/.*outage=([a-z0-9]+).*/\1/p')
  if [[ "$big" == "3600" && "$small" == "none" ]]; then
    pass "s7: real binary flagged a 1h awake-mac gap (outage=$big) and cleared a 1s blip"
  else
    fail "s7: outage-check wrong — 1h gap→'$big' (want 3600), 1s→'$small' (want none), uptime=${uptime}s"
  fi
}

# ---- s8 — outage persistence is read back across a SEPARATE process launch (#27) ------------------
s8() {
  print -r -- "s8: a persisted outage written by one process is read back by a fresh outage-check launch"
  local bin="/Applications/macrec.app/Contents/MacOS/macrec"
  [[ -x "$bin" ]] || bin=".build/debug/macrec"
  if [[ ! -x "$bin" ]]; then skip "s8: no macrec binary"; return; fi
  local suite="com.ikhoon.macrec.prefs"
  # Snapshot + restore the real keys so a running recorder isn't disturbed (the incident's own seam:
  # a stamp written by a dead process must survive to the next launch).
  local savedAt savedSecs
  savedAt=$(defaults read "$suite" recorderOutageAt 2>/dev/null || echo "")
  savedSecs=$(defaults read "$suite" recorderOutageSeconds 2>/dev/null || echo "")
  local now; now=$(date +%s)
  defaults write "$suite" recorderOutageAt -float "$now"
  defaults write "$suite" recorderOutageSeconds -float 64800   # 18h
  local out; out=$("$bin" outage-check | sed -nE 's/.*last-outage-today=([a-z0-9]+).*/\1/p')
  # Restore (or clear) so we leave the tester's prefs exactly as found.
  if [[ -n "$savedAt" ]]; then defaults write "$suite" recorderOutageAt -float "$savedAt"; else defaults delete "$suite" recorderOutageAt 2>/dev/null; fi
  if [[ -n "$savedSecs" ]]; then defaults write "$suite" recorderOutageSeconds -float "$savedSecs"; else defaults delete "$suite" recorderOutageSeconds 2>/dev/null; fi
  if [[ "$out" == "64800" ]]; then
    pass "s8: fresh process read back the persisted same-day outage (last-outage-today=$out)"
  else
    fail "s8: cross-process read-back wrong — got '$out' (want 64800)"
  fi
}

# ---- s9 — eval-fetch caption parsing on the REAL binary (#31), deterministic (no network) -----------
s9() {
  print -r -- "s9: eval-fetch --vtt-file parses a rolling auto-caption to clean deduped text (real binary)"
  local bin=".build/debug/macrec"
  [[ -x "$bin" ]] || bin="/Applications/macrec.app/Contents/MacOS/macrec"
  if [[ ! -x "$bin" ]]; then skip "s9: no macrec binary"; return; fi
  # A rolling YouTube auto-caption (each cue echoes the finalized line, then adds tagged new words).
  cat > "$SCRATCH/cap.vtt" <<'VTT'
WEBVTT
Kind: captions
Language: ja

00:00:00.000 --> 00:00:02.000 align:start position:0%
[音楽]

00:00:02.000 --> 00:00:04.000 align:start position:0%
[音楽]
会議を<00:00:02.500><c> 始めましょう</c>

00:00:04.000 --> 00:00:04.010 align:start position:0%
会議を 始めましょう


00:00:04.010 --> 00:00:06.000 align:start position:0%
会議を 始めましょう
今日の<00:00:04.500><c> 議題です</c>
VTT
  # A standalone [音楽] cue (no speech, no tags) is kept as text — harmless, CER's normalizer strips
  # bracketed non-speech; the rolling echo + tagged-line dedup is what this pins.
  local out; out=$("$bin" eval-fetch --vtt-file "$SCRATCH/cap.vtt" 2>&1)
  if [[ "$out" == "[音楽] 会議を 始めましょう 今日の 議題です" ]]; then
    pass "s9: rolling caption parsed to clean deduped text"
  else
    fail "s9: parse wrong — got '$out'"
  fi
  # The live network path needs yt-dlp; SKIP loudly (never a false pass) when it's absent.
  if command -v yt-dlp >/dev/null 2>&1; then
    print -r -- "  (yt-dlp present — a live 'eval-fetch <url> --lang ja' can build a real corpus)"
  else
    skip "s9-live: yt-dlp not installed — live YouTube fetch unavailable (brew install yt-dlp)"
  fi
}

# ---- s10 — the #36b watchdog is really deployed and alive (KeepAlive) ------------------------------
# Tier-2's value here is what the selftest can't see: the pure decision (watchdogShouldRelaunch) is
# unit-tested, but only a live check proves the KeepAlive LaunchAgent is installed with the right
# arguments AND actually running as a process. Non-destructive: it never kills the recorder.
s10() {
  print -r -- "s10: #36b watchdog LaunchAgent deployed + running (KeepAlive)"
  local wd_plist="$HOME/Library/LaunchAgents/com.ikhoon.macrec.watchdog.plist"
  if [[ ! -f "$wd_plist" ]]; then skip "s10: watchdog not installed (run ./install.sh) — $wd_plist"; return; fi
  grep -q "watchdog-daemon" "$wd_plist" || { fail "s10: plist missing 'watchdog-daemon' arg"; return; }
  grep -q "KeepAlive" "$wd_plist"       || { fail "s10: plist missing KeepAlive (StartInterval is throttled to never on this Mac)"; return; }
  local st; st=$(launchctl print "gui/$(id -u)/com.ikhoon.macrec.watchdog" 2>/dev/null | grep -E "state = " | head -1)
  if ! pgrep -f "macrec watchdog-daemon" >/dev/null; then
    fail "s10: watchdog agent not running (${st:-not loaded}) — KeepAlive should keep it up"
    return
  fi
  pass "s10: watchdog daemon deployed + running (pid $(pgrep -f 'macrec watchdog-daemon' | head -1),${st:+ $st})"
}

# ---- s10kill — DESTRUCTIVE: SIGTERM the recorder, prove the WATCHDOG (not launchd) relaunches it -----
# Opt-in only (./qa.sh s10kill): it terminates the running recorder, so it's not in the default run.
# This is the real end-to-end proof of the self-heal path (§2.14), the thing a pure test can't show.
# It MUST use SIGTERM, not SIGKILL: the recorder's SIGTERM handler exits cleanly (status 0), and the
# main agent's KeepAlive is SuccessfulExit=false — so launchd will NOT relaunch a clean exit. That makes
# the watchdog the ONLY thing that can bring it back, which both isolates the watchdog under test and
# faithfully reproduces the idle-reap (a clean exit ~0) that #36b exists to recover from. A SIGKILL is an
# UNsuccessful exit that the main KeepAlive respawns on its own — so it would false-PASS this check
# whether or not the watchdog works, and never exercise the clean-exit death the watchdog is built for.
s10kill() {
  print -r -- "s10kill: DESTRUCTIVE — SIGTERM the recorder (clean exit); ONLY the watchdog can relaunch it"
  if ! pgrep -f "macrec watchdog-daemon" >/dev/null; then skip "s10kill: watchdog not running (run ./install.sh)"; return; fi
  local before; before=$(pgrep -f "/Applications/macrec.app/Contents/MacOS/macrec$" | head -1)
  if [[ -z "$before" ]]; then skip "s10kill: recorder not running to begin with — nothing to relaunch"; return; fi
  # A menu Quit sets watchdogQuitRequested; make sure it's clear so this reads a genuine crash, not a Quit.
  # (The SIGTERM stop-handler does NOT set that flag — only the menu Quit does — so this stays a crash.)
  defaults delete com.ikhoon.macrec.prefs watchdogQuitRequested 2>/dev/null || true
  kill -TERM "$before" 2>/dev/null
  print -r -- "  SIGTERM'd recorder (was pid $before) — waiting up to 75s for the watchdog's next tick…"
  local waited=0 now=""
  while [[ $waited -lt 75 ]]; do
    sleep 5; waited=$((waited+5))
    now=$(pgrep -f "/Applications/macrec.app/Contents/MacOS/macrec$" | head -1)
    [[ -n "$now" && "$now" != "$before" ]] && break
  done
  if [[ -n "$now" && "$now" != "$before" ]]; then
    sleep 6   # confirm it STAYS up (a single-instance-guard conflict would kill the relaunched copy)
    local still; still=$(pgrep -f "/Applications/macrec.app/Contents/MacOS/macrec$" | head -1)
    if [[ "$still" == "$now" ]]; then pass "s10kill: watchdog relaunched the recorder in ~${waited}s (pid $now) and it stayed up"
    else fail "s10kill: relaunched (pid $now) but then vanished (now '$still') — single-instance conflict?"; fi
  else
    fail "s10kill: recorder NOT relaunched after ${waited}s — watchdog did not self-heal"
  fi
}

# ---- s10quit — DESTRUCTIVE: the complementary guarantee — a deliberate Quit STAYS quit ---------------
# Opt-in only (./qa.sh s10quit). s10kill proves the watchdog relaunches a crash; this proves it does NOT
# relaunch a deliberate Quit. It sets watchdogQuitRequested (what the menu Quit sets), SIGTERMs the
# recorder (clean exit — the main KeepAlive won't relaunch it either), and asserts it stays DOWN across
# more than one watchdog tick. Without this, a regression that made the watchdog ignore the flag would
# fight the user's Quit forever, and only manual testing would catch it.
s10quit() {
  print -r -- "s10quit: DESTRUCTIVE — a deliberate Quit (flag set) must NOT be relaunched by the watchdog"
  if ! pgrep -f "macrec watchdog-daemon" >/dev/null; then skip "s10quit: watchdog not running (run ./install.sh)"; return; fi
  local before; before=$(pgrep -f "/Applications/macrec.app/Contents/MacOS/macrec$" | head -1)
  if [[ -z "$before" ]]; then skip "s10quit: recorder not running to begin with"; return; fi
  defaults write com.ikhoon.macrec.prefs watchdogQuitRequested -bool true
  kill -TERM "$before" 2>/dev/null
  print -r -- "  set quit flag + SIGTERM'd recorder (was pid $before) — asserting it stays DOWN for 75s (>1 tick)…"
  local waited=0 relaunched="" now=""
  while [[ $waited -lt 75 ]]; do
    sleep 5; waited=$((waited+5))
    now=$(pgrep -f "/Applications/macrec.app/Contents/MacOS/macrec$" | head -1)
    [[ -n "$now" && "$now" != "$before" ]] && { relaunched="$now"; break; }
  done
  if [[ -z "$relaunched" ]]; then pass "s10quit: recorder stayed DOWN ${waited}s — deliberate Quit respected"
  else fail "s10quit: recorder RELAUNCHED (pid $relaunched) despite the quit flag — Quit not respected"; fi
  # Restore: clear the flag and bring the recorder back, whatever the verdict.
  defaults delete com.ikhoon.macrec.prefs watchdogQuitRequested 2>/dev/null || true
  launchctl kickstart "gui/$(id -u)/com.ikhoon.macrec" 2>/dev/null || true
}

# ---- s11 — the INSTALLED binary renders the Library window in both appearances (real GUI) -----------
# Tier-2 for UI/library changes: the pure decisions ride `macrec selftest`, but only running the real
# deployed .app in a real GUI session proves the window it renders is not blank/broken. The subcommand
# uses fixture data (no real meeting names) and a throwaway store, so it never touches the user's state.
s11() {
  print -r -- "s11: Library and Today snapshots render in dark+light (installed binary, real GUI)"
  local bin="/Applications/macrec.app/Contents/MacOS/macrec"
  if [[ ! -x "$bin" ]]; then skip "s11: signed app is not installed at /Applications/macrec.app"; return; fi
  local dir="$SCRATCH/shots" today="$SCRATCH/today-shots" out today_out n today_n
  out=$("$bin" library-snapshot "$dir" 2>&1)
  today_out=$("$bin" today-snapshot "$today" 2>&1)
  # 18 shots = {dark,light} × {main, daily, live, status, search, month, month-wide, month-small,
  # summary-web}; the month grid renders at THREE window sizes (a single size hid real breakage),
  # and the summary-web shot is the W1 WKWebView surface via its async harness. A blank/missing
  # mode FAILS the subcommand (snapshotIsBlank refuses an empty PNG), so exit-0 + 18 ≡ real.
  n=$(find "$dir" -name '*.png' 2>/dev/null | wc -l | tr -d ' ')
  today_n=$(find "$today" -name '*.png' 2>/dev/null | wc -l | tr -d ' ')
  if print -r -- "$out" | grep -q "library-snapshot: 18 shots" && [[ "$n" -eq 18 ]] \
     && print -r -- "$today_out" | grep -q "today-snapshot: Retry route PASS" \
     && print -r -- "$today_out" | grep -q "today-snapshot: 2 shot" && [[ "$today_n" -eq 2 ]] \
     && [[ -s "$dir/light/month/library.png" && -s "$dir/light/month-wide/library.png" \
        && -s "$dir/dark/month-small/library.png" \
        && -s "$dir/light/summary/library-web.png" && -s "$dir/dark/summary/library-web.png" \
        && -s "$today/light/today.png" && -s "$today/dark/today.png" ]]; then
    pass "s11: snapshots are non-blank and Retry opens Library through the production route"
  else
    fail "s11: snapshots — Library: $(print -r -- "$out" | tail -2 | tr '\n' ' ') (png count=$n); Today: $(print -r -- "$today_out" | tail -2 | tr '\n' ' ') (png count=$today_n)"
  fi
}

# ---- s12 — elog timestamps (#181): the launchd-run engine writes stamped lines ---------------------
s12() {
  print -r -- "s12: engine log lines carry a date-time stamp (installed binary, real launchd log)"
  local plist="$HOME/Library/LaunchAgents/com.ikhoon.macrec.plist" bin="/Applications/macrec.app/Contents/MacOS/macrec"
  if [[ ! -f "$plist" || ! -x "$bin" ]]; then skip "s12: engine not installed (install.sh)"; return; fi
  local logf; logf=$(plutil -extract StandardErrorPath raw "$plist" 2>/dev/null)
  if [[ -z "$logf" || ! -f "$logf" ]]; then skip "s12: no engine log at StandardErrorPath"; return; fi
  if [[ "$logf" -ot "$bin" ]]; then skip "s12: engine has not logged since this build — kickstart it and re-run"; return; fi
  # Judge the newest ENGINE line, not tail -1: children (whisper-cli, NSLog) share this fd and
  # write their own unstamped lines — those are not elog's to stamp. Head-anchored on purpose:
  # a child line merely CONTAINING "engine: " mid-line can't flake the check, while a build that
  # DROPS the stamp still matches (bare "engine: " at column 0) and then FAILs the regex below.
  local last; last=$(tail -500 "$logf" | grep -E '^([0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} )?engine: ' | tail -1)
  if [[ -z "$last" ]]; then skip "s12: no engine lines in the log tail yet"; return; fi
  if [[ "$last" =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2} ' ]]; then
    pass "s12: stamped — ${last:0:60}"
  else
    fail "s12: newest engine line lacks a stamp — ${last:0:80}"
  fi
}

# ---- s13 — codex summary outside a Git repo (reproduces the launchd cwd failure) ------------------
s13() {
  print -r -- "s13: summary-shaped codex run outside a Git repo (real CLI, --skip-git-repo-check)"
  local codex_bin; codex_bin=$(PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$HOME/bin:$PATH" command -v codex 2>/dev/null || true)
  if [[ -z "$codex_bin" ]]; then skip "s13: codex CLI not installed"; return; fi
  local tx="$SCRATCH/2026-07-19-1000-standup.md" out="$SCRATCH/2026-07-19-1000-standup-sum.md"
  print -r -- "[10:00:00] Me: Shipped the retry route and verified Codex outside Git." > "$tx"
  local prompt="Summarize this one-line transcript in one short bullet."
  local cmd="cd /tmp && { printf '%s\\n\\n' $(printf '%q' "$prompt"); cat $(printf '%q' "$tx"); }"
  cmd+=" | codex exec --skip-git-repo-check --ephemeral --sandbox read-only --color never - > $(printf '%q' "$out.partial")"
  cmd+=" && { printf '# %s\\n\\n' '2026-07-19-1000-standup-sum'; cat $(printf '%q' "$out.partial"); } > $(printf '%q' "$out.partial2")"
  cmd+=" && mv $(printf '%q' "$out.partial2") $(printf '%q' "$out") && rm -f $(printf '%q' "$out.partial")"
  if PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$HOME/bin:$PATH" /bin/zsh -lc "$cmd" >"$SCRATCH/s13.log" 2>&1; then
    local head1 body
    head1=$(head -1 "$out" 2>/dev/null)
    body=$(tail -n +3 "$out" 2>/dev/null | tr -d '[:space:]')
    if [[ "$head1" == "# 2026-07-19-1000-standup-sum" && -n "$body" && ! -f "$out.partial" ]]; then
      pass "s13: codex wrote + promoted summary outside Git ($(wc -c < "$out" | tr -d ' ') bytes)"
    else
      fail "s13: output malformed — head1='$head1' body-empty=$([[ -z "$body" ]] && echo yes || echo no) partial-left=$([[ -f "$out.partial" ]] && echo yes || echo no)"
    fi
  else
    fail "s13: codex exited non-zero — $(head -3 "$SCRATCH/s13.log" | tr '\n' ' ')"
  fi
}

print -r -- "macrec QA (tier 2) — scratch: $SCRATCH"
if [[ $# -eq 0 ]]; then s1; s2; s3; s4; s5; s6; s7; s8; s9; s10; s11; s12; s13; else for s in "$@"; do "$s"; done; fi
print -r -- ""
print -r -- "qa: $PASS passed, $FAIL failed, $SKIP skipped"
[[ $FAIL -eq 0 ]] || exit 1
