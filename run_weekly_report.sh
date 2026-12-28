#!/bin/bash
# Weekly report catch-up runner.
#
# The LaunchAgent fires this on five calendar slots (Mon 10:30 primary, then
# Mon 14:00 / Mon 18:00 / Tue 10:30 / Wed 10:30 as retries) AND at every
# login/boot (RunAtLoad). A per-week guard ensures the report is sent only
# once per week: the first slot that succeeds stamps the week and every later
# fire is a no-op, so a failed send retries on a timer rather than waiting for
# the next login/boot.
#
# The "report week" rolls over at Monday 10:30 -- this MUST match the primary
# plist slot. If the threshold were later than the first fire, that fire would
# resolve `target` to the previous week, find it already stamped, and skip
# forever. `target` is the date of the most recent Monday whose 10:30 slot has
# already passed; once we send for that week we record it in the stamp file so
# later fires don't re-send.

set -euo pipefail

# Resolved from this script's own location, so renaming the folder only
# requires updating the LaunchAgent plist.
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STAMP="$DIR/.last_sent_week"
PYTHON="/opt/homebrew/Caskroom/miniforge/base/envs/cli/bin/python3"
# v2 (2026-12-07): free sources (OpenAlex/arXiv/RSS) + Claude Code summary.
# The old Gemini-grounding generator is weekly_report_generator.py (kept, unused).
SCRIPT="$DIR/20261207_weekly_report_v2.py"
SCRIPT_ARGS=(--send)

# Date-classified logging: everything below (this script's messages plus the
# generator's stdout/stderr) is appended to a per-day file under logs/.
LOGDIR="$DIR/logs"
mkdir -p "$LOGDIR"
LOGFILE="$LOGDIR/weekly_report_$(date +%Y-%m-%d).log"
exec >> "$LOGFILE" 2>&1

now_epoch=$(date +%s)
dow=$(date +%u)                                   # 1=Mon .. 7=Sun
this_monday=$(date -v-$((dow - 1))d +%Y-%m-%d)    # date of this week's Monday
threshold_epoch=$(date -j -f "%Y-%m-%d %H:%M" "$this_monday 10:30" +%s)

if [ "$now_epoch" -ge "$threshold_epoch" ]; then
    target="$this_monday"
else
    # This week's Monday 10:30 hasn't happened yet -> last week's slot applies.
    target=$(date -v-7d -j -f "%Y-%m-%d" "$this_monday" +%Y-%m-%d)
fi

ts() { date '+%Y-%m-%d %H:%M:%S'; }

if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$target" ]; then
    echo "$(ts) [runner] week $target already sent, skipping."
    exit 0
fi

# A failed send is otherwise silent. The retry slots above now bound the delay
# to hours instead of days, but surface the failure anyway as a desktop
# notification (argv-passed, so no AppleScript quoting issues).
notify_failure() {
    /usr/bin/osascript - "$1" "$LOGFILE" <<'APPLESCRIPT' 2>/dev/null || true
on run argv
    display notification ("주차 " & item 1 of argv & " 발송 실패. 로그: " & item 2 of argv) ¬
        with title "Weekly Report" subtitle "다음 예약 시각(또는 로그인/부팅 시)에 재시도합니다" sound name "Basso"
end run
APPLESCRIPT
}

echo "$(ts) [runner] sending weekly report for week $target ..."
cd "$DIR"
if ! "$PYTHON" "$SCRIPT" "${SCRIPT_ARGS[@]}"; then
    # Stamp deliberately left unchanged so the next slot / login retries.
    echo "$(ts) [runner] FAILED for week $target; stamp unchanged, will retry."
    notify_failure "$target"
    exit 1
fi

# Only reached if the generator exited 0. Record the week so we don't re-send
# on the later retry slots or subsequent logins.
echo "$target" > "$STAMP"
echo "$(ts) [runner] done, recorded week $target."
