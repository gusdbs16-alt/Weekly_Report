# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

A single-file automation that builds a Korean-language weekly report (weather-radar /
cloud-physics papers, a notable AI paper from any field, and general news), renders it as
inline-styled HTML, and emails it. This is its own git repository, separate from the parent
`CLI/` repo.

**The live generator is `20261207_weekly_report_v2.py`** (since 2026-12-07). It collects
candidates from free public sources and uses an LLM only to select and summarize: the Gemini
API first (since 2026-12-15), Claude Code (the user's subscription, headless) as fallback. The old Gemini-grounding generator,
`weekly_report_generator.py`, is kept for reference but nothing runs it.

## Commands

```bash
conda activate cli
python 20261207_weekly_report_v2.py            # DRY RUN (default): writes output/YYYYMMDD_weekly_report.html, no email
python 20261207_weekly_report_v2.py --no-ai    # dry run of the no-AI fallback path
python 20261207_weekly_report_v2.py --send     # real email + records sent items in .sent_items.json

# The real scheduled path (respects the once-per-week guard; runs v2 with --send)
./run_weekly_report.sh
```

There are no tests, linters, or build steps. **Use the default dry run while developing** —
only `--send` emails. Each run (dry or not) costs one Gemini call of roughly 35K input /
16K output tokens (mostly thinking), about $0.09 at the paid `gemini-3.8-flash` price through
2026-12-31 and double that from 2027-01-01.

To test under launchd-like conditions (no shell profile, no Claude Code session vars):

```bash
env -i HOME="$HOME" USER="$USER" LOGNAME="$USER" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
  /opt/homebrew/Caskroom/miniforge/base/envs/cli/bin/python3 20261207_weekly_report_v2.py
```

Testing from inside a Claude Code session without `env -i` is misleading: the child `claude`
inherits the parent session's auth and succeeds even when a scheduled run would not.

## Configuration

Secrets are read from **`.env` next to the script** (gitignored, mode `600`; moved here from
`/Users/hsyoon/CLI/.env` on 2026-12-17), else from `../.env` if that is missing. Keys: `CLAUDE_CODE_OAUTH_TOKEN` (long-lived token from
`claude setup-token`; needed for the Claude fallback in unattended runs), `EMAIL_USER`, `EMAIL_PASSWORD`
(Gmail app password), optional `EMAIL_RECIPIENT`, `EMAIL_CC` (comma-separated),
`GEMINI_API_KEY` (primary engine), `OPENALEX_API_KEY` (free personal key,
strongly recommended — see below). Never commit `.env`.

**OpenAlex budget:** without a key, OpenAlex charges every request against a daily budget
*shared by everyone behind the same public IP* (1000 credits/day, a search costs 10, resets at
midnight UTC = 09:00 KST). One run uses ~24–34 searches, so ~3–4 dev runs in a day exhaust it —
and on a shared campus network others can exhaust it for you. On the first 429 the script stops
calling OpenAlex for the rest of the run; with no radar candidates the run aborts
(`후보가 부족해 중단`) and the next slot retries. Get a key at
https://help.openalex.org/api/authentication/ and put it in `.env` as `OPENALEX_API_KEY`
(sent as `Authorization: Bearer`). Don't request a key on the user's behalf — the signup
endpoint needs their email address.

Tunables are constants at the top of the v2 script: `RECENT_YEARS` (paper recency window, 3),
`NEWS_DAYS` (7), `N_RADAR`/`N_AI` (papers per section), `RADAR_TOPICS`/`AI_TOPICS` and how
many are rotated in per week, `JOURNALS` (journal whitelist), `RESERVED_RADAR`, `AI_JOURNALS`,
`AI_IMPACT_N`/`AI_BUZZ_N`, `GEMINI_MODEL`.

## Architecture (v2 pipeline, `20261207_weekly_report_v2.py`)

1. **Collect (free, no keys).**
   - Radar/cloud and meteorological AI papers from **OpenAlex**, restricted to the 51 journals in
     `JOURNALS` (`has_abstract`, published within `RECENT_YEARS`). Each week a seeded (ISO
     year+week) sample of topics is drawn; per topic it mixes the 3-year pool with the last 90
     days, both relevance-ranked on title+abstract, widening to full text only when few match.
     `take_papers()` prefers distinct journals within a topic. Requests retry 3x (OpenAlex
     occasionally returns truncated JSON).
   - `RESERVED_RADAR` holds weekly candidate slots for IEEE and Korean journals, which topic
     search alone under-represents (see Gotchas).
   - General AI papers (any field): `collect_ai_impact()` samples the most-cited AI papers of the
     last 1 and 3 years in `AI_JOURNALS`; `collect_ai_buzz()` takes the most-upvoted **Hugging
     Face Daily Papers** of the last 7 days (arXiv preprints).
   - AI preprints from **arXiv** `physics.ao-ph` (newest, ML keywords).
   - News from **Yonhap RSS** (`economy`, `politics`/`international`/`northkorea`, `society`,
     `market`) plus **Google News RSS** search per category, last `NEWS_DAYS`.
   - Already-sent papers (normalized title) and news links in `.sent_items.json` are excluded.
2. **Select + summarize.** Candidates are numbered (`R#`, `A#`, `N#`) and sent to
   **Gemini** (`GEMINI_MODEL`, no search grounding, `response_json_schema`). The fallback is
   `claude -p` with `--tools ""`, `--strict-mcp-config`, `--setting-sources ""`, a custom
   `--system-prompt` and `--json-schema` (cuts context from ~114K to ~1K tokens of overhead and
   forbids tool use). The model returns **ids only** plus Korean title/summary; `resolve()` joins
   ids back to the source records, so **links, authors and journals always come from the
   source data and cannot be hallucinated.**
3. **Fallback chain:** gemini → gemini again after 60s → `claude -p` →
   rule-based selection with raw abstract excerpts. The email always goes out; the footer
   names the engine that actually ran.
4. **Render** inline-CSS HTML (with `<meta charset="utf-8">` — without it browsers mis-decode
   the Korean when opening the file locally) and **send** via Gmail SMTP as UTF-8.
5. Only after a successful `--send` is `.sent_items.json` updated.

### Why v2 exists (2026-12-07)

All four Monday slots on 2026-12-07 failed with `429 RESOURCE_EXHAUSTED` from Gemini
**Google Search grounding**, while the same model without grounding still answered: the
grounding quota, not the model, was exhausted. Gemini 3.x models then returned
`402 Your prepayment credits are depleted` even without grounding, and `gemini-2.5-flash` is
being retired. Rather than pay for grounding, v2 gets real papers/news from free sources and
limits the LLM to selection and summarization.

On 2026-12-15 the Gemini key answered again and the user asked to use it, so Gemini became the
primary engine and Claude the fallback. `gemini-2.5-flash` was shut down on 2026-12-01 (requests
are routed to `gemini-3.5-flash-lite`), hence `gemini-3.8-flash`. Grounding stays off.

## Legacy architecture (`weekly_report_generator.py`, unused)

`execute_full_report_task()` orchestrates four stages; all live in `weekly_report_generator.py`:

1. **`get_automated_content()`** — Sends a fixed Korean prompt to `gemini-2.5-flash` with the
   `google_search` tool enabled, demanding a strict JSON schema (`keywords`, `radar_papers`,
   `ai_papers`, `news`). Strips ```` ```json ```` fences before `json.loads`. Hardened with:
   retry loop (`max_retries=6`, backoff 30→60→120→240→480s) for transient/503 errors, and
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

If the logs *are* there, the run reached the generator — read what it logged:

- `gemini 실패: ...` → 402/429 means AI Studio credits or quota, 503 is transient. The run
  falls through to Claude by itself.
- `claude 실패: ... Not logged in` → `CLAUDE_CODE_OAUTH_TOKEN` is missing/expired in
  `.env`; regenerate with `claude setup-token`. The report still went out via a fallback
  engine unless SMTP also failed — check the footer of `output/` HTML or the `engine=` log line.
- `SMTP 실패` → Gmail app password / network; the stamp stays unset and the next slot retries.
- `후보가 부족해 중단` → OpenAlex/arXiv/RSS all failing (network) or the topic lists exhausted
  by `.sent_items.json`.
- (Legacy generator only) `All N attempts failed` at every slot was the Gemini 503/429 path,
  not a scheduling fault.

Confirm all five slots are actually registered with:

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
match the env var names above. Note it runs the **legacy** `python weekly_report_generator.py`
directly, bypassing the week-stamp guard entirely — and v2 is not set up there (its Claude
fallback needs the local `claude` CLI and subscription token).

## Gotchas

- v2's `SELECTION_SCHEMA`, `build_prompt()` and `resolve()` must change together: the
  model returns candidate ids (`R#`/`A#`/`N#`), and `resolve()` rejects ids that don't match a
  section's prefix or are out of range.
- Korean style is driven by `GLOSSARY` and the 작성 규칙 in `build_prompt()`: paper text in
  『대기』 (Korean Meteorological Society) academic prose ("~하였다"), field-standard terms
  (DSD → 입자크기분포, melting layer → 융해층, KDP → 비차등위상차, hydrometeor classification →
  대기수상체 분류 …), English in parentheses where the Korean term is not settled. The user
  asked for this explicitly — add terms to `GLOSSARY` rather than loosening the rules.
- `claude -p` must keep `--tools ""` and `--setting-sources ""`: candidate abstracts and news
  text are untrusted input, and without these flags the call also loads ~114K tokens of
  CLAUDE.md/MCP/skill context.
- Never sort OpenAlex full-text search by date: it fills the pool with unrelated papers (this
  once put a veterinary journal among the radar candidates).
- IEEE papers mostly carry a `YYYY-01-01` publication date in OpenAlex, so the 90-day pool misses
  them. That is why IEEE has reserved slots.
- OpenAlex lacks abstracts for most Elsevier/Springer papers (Atmospheric Research ~20%, AAS ~16%
  covered), and those are dropped. Tested 2026-12-15: Semantic Scholar, Crossref and DOAJ have
  almost none of them, and link.springer.com blocks automated access. Publisher API keys are the
  untested option.
- Gemini pads thin sources: news leads are often one sentence, and asking for exactly two made it
  invent causes and attributions. Keep the "1~2문장" and no-added-claims rules in `build_prompt()`.
- Yonhap RSS feeds hold only the latest ~120 items (about a day), so news skews toward the
  day of the run; Google News search covers the full `NEWS_DAYS` window.
- Schema mismatch note: the parent `/Users/hsyoon/CLAUDE.md` describes this project as using
  Apple Mail, Gemini 2.0 Flash, a **Monday 09:30** schedule, and logs at `CLI/weekly_report.log`.
  All four are stale. The actual code uses Gmail SMTP, free sources + Gemini API with Claude Code fallback (v2), the
  LaunchAgent's primary fire is **Monday 10:30** (plus four retry slots), and logs live in
  `logs/` under this repo. Trust this file / the code over that description.
- The stale `weekly_report.log` and `weekly_report_err.log` at this repo's root are leftovers
  from the pre-`run_weekly_report.sh` setup; nothing writes to them anymore. Read `logs/`.
