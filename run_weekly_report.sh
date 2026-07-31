#!/bin/bash
# Weekly report catch-up runner.
#
# The LaunchAgent fires this on the Monday 15:00 schedule AND at every
# login/boot (RunAtLoad). A per-week guard ensures the report is sent only
# once per week: if the Mac was powered off at the scheduled Monday 15:00
# slot, launchd skips that calendar fire, but the next login/boot runs this
# script, sees the week hasn't been sent yet, and sends the missed report.
#
# The "report week" rolls over at Monday 15:00. `target` is the date of the
# most recent Monday whose 15:00 slot has already passed; once we send for
# that week we record it in the stamp file so later logins don't re-send.

set -euo pipefail

DIR="/Users/hsyoon/CLI/Weekly_report"
STAMP="$DIR/.last_sent_week"
PYTHON="/opt/homebrew/Caskroom/miniforge/base/envs/cli/bin/python3"
SCRIPT="$DIR/weekly_report_generator.py"

# Date-classified logging: everything below (this script's messages plus the
# generator's stdout/stderr) is appended to a per-day file under logs/.
LOGDIR="$DIR/logs"
mkdir -p "$LOGDIR"
LOGFILE="$LOGDIR/weekly_report_$(date +%Y-%m-%d).log"
exec >> "$LOGFILE" 2>&1

now_epoch=$(date +%s)
dow=$(date +%u)                                   # 1=Mon .. 7=Sun
this_monday=$(date -v-$((dow - 1))d +%Y-%m-%d)    # date of this week's Monday
threshold_epoch=$(date -j -f "%Y-%m-%d %H:%M" "$this_monday 15:00" +%s)

if [ "$now_epoch" -ge "$threshold_epoch" ]; then
    target="$this_monday"
else
    # This week's Monday 15:00 hasn't happened yet -> last week's slot applies.
    target=$(date -v-7d -j -f "%Y-%m-%d" "$this_monday" +%Y-%m-%d)
fi

ts() { date '+%Y-%m-%d %H:%M:%S'; }

if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$target" ]; then
    echo "$(ts) [runner] week $target already sent, skipping."
    exit 0
fi

echo "$(ts) [runner] sending weekly report for week $target ..."
cd "$DIR"
"$PYTHON" "$SCRIPT"
# Only reached if the generator exited 0 (set -e). Record the week so we
# don't re-send on subsequent logins; a failed send leaves the stamp
# unchanged so it retries on the next login/boot.
echo "$target" > "$STAMP"
echo "$(ts) [runner] done, recorded week $target."
