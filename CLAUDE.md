# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A single-file automation (`weekly_report_generator.py`) that uses the Gemini API with
Google Search grounding to build a Korean-language weekly report (weather-radar/cloud-physics
papers, an AI-in-meteorology paper, and general news), renders it as inline-styled HTML, and
emails it. This is its own git repository, separate from the parent `CLI/` repo.

## Commands

```bash
# Local run (requires .env, see below) — always sends, ignores the week guard
conda activate cli            # or: pip install -r requirements.txt
python weekly_report_generator.py

# Exercise the real scheduled path (respects the once-per-week guard)
./run_weekly_report.sh
```

There are no tests, linters, or build steps. Running the script executes the full pipeline
end-to-end, including sending a real email — there is no dry-run flag, so guard live runs.
`run_weekly_report.sh` is the safer of the two: it no-ops if the current report week was
already sent.

## Configuration

Secrets are read from environment variables, loaded from `.env` in the current dir, then
`../.env`, then the default search path. Required: `GEMINI_API_KEY`, `EMAIL_USER`,
`EMAIL_PASSWORD` (Gmail app password). Optional: `EMAIL_RECIPIENT`, `EMAIL_CC` (CC supports
comma-separated addresses). `.env` is gitignored — never commit it.

## Architecture (single-file pipeline)

`execute_full_report_task()` orchestrates four stages; all live in `weekly_report_generator.py`:

1. **`get_automated_content()`** — Sends a fixed Korean prompt to `gemini-2.5-flash` with the
   `google_search` tool enabled, demanding a strict JSON schema (`keywords`, `radar_papers`,
   `ai_papers`, `news`). Strips ```` ```json ```` fences before `json.loads`. Hardened with:
   retry loop (`max_retries=3`, exponential backoff 30→60→120s) for transient/503 errors, and
   a 300s hard timeout via `ThreadPoolExecutor` (the SDK has no native timeout). Returns `None`
   on empty response or after all retries fail.
2. **URL validation** (inside `get_automated_content`) — `validate_url()` does a HEAD then GET
   with a browser User-Agent. Any link that fails is **replaced with a Google search URL** built
   from the paper's `title_en` (preferred) so the email never ships a dead link.
3. **`generate_report_html()`** — String-templated HTML with all CSS inline (required for email
   clients). Section colors and category styling are hardcoded dicts.
4. **`send_email_via_smtp()`** — Sends via Gmail SMTP (`smtp.gmail.com:587`, STARTTLS).

`__main__` calls the task and `sys.exit(1)` on failure so CI can detect failed runs.

## Automation

The live schedule is a **macOS LaunchAgent**:
`~/Library/LaunchAgents/com.hsyoon.weekly_report.plist`. It does *not* invoke Python
directly — it runs `run_weekly_report.sh`, with a `StartCalendarInterval` **array** of five
slots plus `RunAtLoad: true`:

| Slot | Weekday / Hour / Minute | Role |
|------|-------------------------|------|
| **Mon 10:30** | 1 / 10 / 30 | primary send |
| Mon 14:00 | 1 / 14 / 0 | retry |
| Mon 18:00 | 1 / 18 / 0 | retry |
| Tue 10:30 | 2 / 10 / 30 | retry |
| Wed 10:30 | 3 / 10 / 30 | last retry |

`run_weekly_report.sh` is a **catch-up runner**, and that pairing is the whole design:

- The four slots after the primary are **retries, not extra sends** — the per-week stamp
  guard turns an already-sent week into an instant no-op. They exist so a failed send
  retries on a timer. Before they existed the only retry trigger was `RunAtLoad`, i.e. the
  next login/boot, which pushed failed weeks out by 1–5 days (see the 2026-09-22 analysis
  below).
- launchd silently *skips* a calendar fire if the Mac was asleep/off at that moment.
  `RunAtLoad` re-runs the script at every login/boot, so a week where the Mac was off for
  all five slots still goes out.
- The per-week guard uses the `.last_sent_week` stamp file (gitignored). The "report week"
  rolls over at **Monday 10:30**: `target` is the most recent Monday whose 10:30 slot has
  passed. If the stamp already equals `target`, the script exits 0 without sending.
- ⚠️ **The threshold in the script and the primary plist slot must stay in sync.** They are
  two independent hardcoded copies of "Monday 10:30" (`run_weekly_report.sh`, the
  `threshold_epoch=` line). If the threshold is ever *later* than the first fire, that fire
  resolves `target` to the *previous* week, finds it already stamped, and skips — silently,
  forever. Change both or neither.
- The stamp is written **only after the generator exits 0** (`set -e`), so a failed send
  leaves it stale and retries at the next slot.
- Interpreter is hardcoded: `/opt/homebrew/Caskroom/miniforge/base/envs/cli/bin/python3`
  (the `cli` conda env) — launchd gets no shell profile, so no `conda activate`.
- Logs: the script `exec`s all output (its own plus the generator's) to
  `logs/weekly_report_$(date +%Y-%m-%d).log`; the plist separately captures
  `logs/launchd.log` / `logs/launchd.err.log`.

After editing the plist, reload it or the schedule change won't take effect:

```bash
launchctl bootout gui/$(id -u)/com.hsyoon.weekly_report
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.hsyoon.weekly_report.plist
```

`RunAtLoad` fires **immediately** on `bootstrap`, so before reloading, confirm the current
week is already stamped — otherwise the reload sends a real email. Dry-run the guard by
replaying the `target` computation against `.last_sent_week` first.

Note: the plist lives outside `CLI/`, which the parent CLAUDE.md marks off-limits — get
explicit permission before editing it.

### Why the primary slot is 10:30 and not 15:00 (2026-09-22)

The schedule ran at **Monday 15:00** from 2026-07-20 to 2026-09-21. Over ten report weeks,
five shipped on Monday (15:01–16:13) and five shipped 1–5 days late. Log review found two
stacked causes:

- **Monday 15:00 KST (06:00 UTC) collides with a `gemini-2.5-flash` demand peak.** All 9
  recorded 15:00 fires failed on the first attempt (503 ×7, timeout ×1, DNS ×1). All 5
  off-peak catch-up runs (09:41, 10:09, 11:04, 17:45, 21:22) succeeded on the first attempt
  with no errors. The retry backoff absorbed some of it — that is the 15:01→16:13 jitter —
  but exhausted entirely on 2026-08-03, 08-24, 08-31 and 09-21.
- **Retry exhaustion had no timer.** The delivery moment then became "whenever the user next
  reboots", which is arbitrary — the 2026-08-03 week went out the following **Saturday
  21:23**, 5 days late.

Raising `max_retries` 3→6 did not fix it (08-31 and 09-21 still burned all six), because the
whole ~15.5-minute backoff window sits inside the same demand spike. Moving off the peak and
adding timer-based retry slots addresses both. If 503s reappear at 10:30, the next lever is a
model fallback on persistent 503, not more retries.

### Debugging "the report didn't go out"

**A present plist file does not mean the job is registered.** Diagnose in this order — the
first two catch the failure mode seen on 2026-07-31, where the agent had silently vanished
and no report went out for the 2026-07-27 week:

```bash
# 1. Is it registered with launchd at all?
launchctl print gui/$(id -u)/com.hsyoon.weekly_report | head -3
#    "Could not find service ..." => not loaded; nothing ran, so there are no logs to read.
#    Re-register: launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.hsyoon.weekly_report.plist

# 2. Is macOS Background Task Management blocking it?
sfltool dumpbtm | grep -A7 "Name: bash"
#    The entry displays as "bash" (its Executable Path is /bin/bash), not by label;
#    match on Identifier "8.com.hsyoon.weekly_report" / the plist URL to confirm.
#    Disposition must read "allowed". If it reads "disallowed", launchd will NOT
#    auto-load the agent at login, and `bootstrap` only holds until the next logout.
#    Only fixable in the GUI: System Settings > General > Login Items & Extensions
#    > Allow in the Background. There is no supported CLI toggle (do not use
#    `sfltool resetbtm` — it wipes the whole database).

# 3. Only if the above are healthy, read the run logs.
ls -la logs/ && cat logs/weekly_report_$(date +%Y-%m-%d).log
```

Absence of a `logs/weekly_report_<date>.log` for a date the Mac was booted is itself the
signal that the agent never fired — `RunAtLoad` should produce one on every login/boot, and
the calendar slots should produce one on every Mon/Tue/Wed the Mac was awake. Cross-check
boot times with `last reboot`.

If the logs *are* there and show `All N attempts failed` at every slot, that is the Gemini
503 path, not a scheduling fault — read the section above. Confirm all five slots are
actually registered with:

```bash
launchctl print gui/$(id -u)/com.hsyoon.weekly_report | grep -A5 calendarinterval \
  | grep -E '"(Minute|Hour|Weekday)"' | paste - - -
```

To verify the agent survives a session teardown without waiting for a reboot, **log out and
back in**, then confirm the service is found again and today's log ends in
`already sent, skipping`. That test is safe whenever the current week is already sent — the
stamp guard suppresses the email.

`.github/workflows/weekly_report.yml` also defines a GitHub Actions job, but it is
**`workflow_dispatch` only** (no cron), so it sends only when triggered manually. Its secrets
match the env var names above. Note it runs `python weekly_report_generator.py` directly,
bypassing the week-stamp guard entirely.

## Gotchas

- The prompt and all report copy are Korean and the schema is enforced only by prompt text —
  if you change the JSON keys in the prompt, update `generate_report_html()` to match, or it
  will `KeyError`.
- Schema mismatch note: the parent `/Users/hsyoon/CLAUDE.md` describes this project as using
  Apple Mail, Gemini 2.0 Flash, a **Monday 09:30** schedule, and logs at `CLI/weekly_report.log`.
  All four are stale. The actual code uses Gmail SMTP and `gemini-2.5-flash`, the LaunchAgent's
  primary fire is **Monday 10:30** (plus four retry slots), and logs live in `logs/` under this
  repo. Trust this file / the code over that description.
- The stale `weekly_report.log` and `weekly_report_err.log` at this repo's root are leftovers
  from the pre-`run_weekly_report.sh` setup; nothing writes to them anymore. Read `logs/`.
