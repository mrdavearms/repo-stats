# Repo Stats: Claude Code context

This file holds what every session needs: the decisions already made, the traps and the commands. Detail (architecture, data shapes, dashboard and email layout, the full watch-out list, all commands) lives in [docs/PROJECT_REFERENCE.md](docs/PROJECT_REFERENCE.md). Cut to this size on 2026-12-11 following Anthropic's "Unhobbling agent harnesses" guidance; nothing was deleted, only moved.

## What this is

A self-hosted GitHub Pages dashboard and a daily email that track traffic, release downloads and stars for Dave's five public repos (`bulk-pdf-extractor-and-generator`, `student-doc-redactor`, `naplan-cohort-tracker`, `naplan-cohort-tracker-releases`, `locker-manager`). No backend, no database, no build step: one bash/curl/jq workflow (`.github/workflows/collect-stats.yml`) runs daily, writes `data/traffic.json` and `data/releases.json`, and sends the email; `index.html` reads the JSON.

**The email is the primary product; the dashboard is secondary.** It is built in the "Send daily email summary" step from the committed `data/*.json` files plus `/tmp/collect_warnings.txt` (written by the collect step's `warn()` on every fetch failure).

**Live:** https://mrdavearms.github.io/repo-stats/
**Repo:** https://github.com/mrdavearms/repo-stats

## Branches and the bot

The repo has only `main`, and Dave approves pushes to it.

- **The workflow commits to `main` directly** (via the bot). If you're working on changes locally, pull before pushing to avoid conflicts.
- **A stale local clone makes the data look "frozen" even when nothing is broken.** The bot pushes a new data commit every day, so a local checkout goes out of date fast. Before concluding the pipeline is dead because the latest date looks old, `git fetch` and compare `HEAD` vs `origin/main` — the live data lives on the remote, not your working copy. (This is the usual cause of a "my stats stopped updating / look wrong" scare.)

## Stop and ask Dave first

These are hard or impossible to undo:

- **Rewriting, reformatting or back-filling past entries in `data/*.json`.** GitHub keeps traffic for only 14 days, so these files are the only copy of everything older.
- **Changing the shape of the data files** (renaming or removing a field). The dashboard and the email read old entries too.
- **Changing the schedule, disabling the workflow, or changing who gets the email.**
- **Anything touching the three secrets** (rotating the token or the Gmail app password).

## Do not re-propose

**NAPLAN is two repos, and that is deliberate.** `naplan-cohort-tracker` is the source repo: its `release.yml` builds the installers and creates every release as a **draft** (`releaseDraft: true`) so they can be reviewed, then mirrors the public downloads — plus a Pages install page — to `naplan-cohort-tracker-releases`. So the source repo has **zero public releases by design** and the mirror holds all the real download numbers. Both are tracked: source for traffic/stars, mirror for downloads. Do not "fix" the drafts by publishing them — that creates a duplicate public download point outside the install page and outside the mirror's stats. (This was misdiagnosed as a broken release pipeline on 2026-07-20; it is not.)

- **No external dependencies**: The workflow uses only curl and jq (pre-installed on GitHub runners). The dashboard uses only Chart.js from CDN. This is intentional — keep it zero-maintenance.

## Repo Secrets (3 required)

| Secret | Purpose |
|--------|---------|
| `GH_STATS_TOKEN` | PAT (classic) with `repo` scope — needed for traffic API even on public repos |
| `GMAIL_ADDRESS` | Gmail address for daily email reports |
| `GMAIL_APP_PASSWORD` | Gmail App Password (not regular password) for SMTP |

The workflow checks token expiry via the `github-authentication-token-expiration` response header and warns in the email 30 days before expiry.

## Silent traps (each fails with no error)

- **Absence of data is never zero.** Two separate bugs came from the same mistake and both are now guarded — keep the rule in mind before adding any new metric:
  1. **Draft releases are excluded from download counts** (`select(.draft | not)` when building the release snapshot). Draft assets are reachable only with push access, so their `download_count` is the maintainer/CI, never the public. Counting them reported phantom installs for `naplan-cohort-tracker`.
  2. **A failed fetch skips its write rather than recording 0.** All API calls go through `gh_fetch()` (5 attempts, linear backoff, non-zero return on total failure); each write is guarded by a `*_OK` flag. A GitHub partial outage on 2026-07-20 previously wrote `0 downloads` over the mirror's true 72 and zeroed star/fork/watcher counts. `views`/`clones`/`star_events` merge additively so an empty body is already a no-op there and they need no guard.
  `scripts/verify.sh` checks the guards still hold: it runs the collection step with every `curl` failing against a copy of `data/` and fails unless both JSON files come back byte-identical.
- **Deduplication by date**: Traffic data merges by replacing existing entries for the same date (GitHub updates current-day counts on subsequent calls). Never duplicate a date.
- **Referrer `unique` field can be null**: GitHub's API sometimes returns null for referrer unique counts. The dashboard displays `—` and the workflow coalesces to 0.
- **YAML-safe shell**: Heredocs with colons break YAML parsing. All email/HTML content is built via `printf` and shell variables, never raw heredocs with colons at line start.
- **Asset classification lives in one place: the collector.** `INSTALLER_REGEX` and `UPDATER_REGEX` (job-level env) stamp each asset with `installer` / `updater` / `platform` (windows | mac | linux | other) in `releases[]`. The dashboard and the email read the flags. The dashboard's `isInstaller()` / `platformOf()` helpers carry a copy of the rules only as a fallback for old data — if you change the regexes, change the helpers too.
- **A `.zip` with a sibling `<name>.blockmap` is not an installer.** It is electron-updater's Mac update bundle (today only `locker-manager` has one), and the collector stamps it `installer: false`; people download the `.dmg`. The dashboard's `isInstaller()` fallback does not carry this rule, because it only applies to data written before the flags existed. Keep the rule in the collector if you touch `INSTALLER_REGEX`.
- **GitHub retains traffic for only 14 days.** If the Action is broken for 14+ days, data is permanently lost. Check Action health if you haven't looked in a while.
- **`actions/checkout` is pinned to `@v5`** (bumped from v4 on 2026-06-13, ahead of GitHub forcing Node 20 actions off after 2026-06-16). It's the only external Action; keep it current.

## Locker Manager

`locker-manager` (added 2026-10-10) is one repo for source and downloads, like Doc Redactor. Every 0.x release is a GitHub pre-release, which the collector counts (only drafts are excluded). Two things make its figures read differently from the other apps:

- The app checks for updates at launch **and every 4 hours while open**, so its update checks per computer run higher than the other apps'. Compare it with itself over time, not with the other apps.
- Its `rollout.yml` (staged rollout) re-uploads `latest.yml` / `latest-mac.yml` with `--clobber`, which replaces the asset and resets its download count to 0. Expect a "revised down" day in update checks after each rollout change. Installer counts are unaffected.

Its asset list and download page: *Locker Manager* in the reference doc.

## Adding a tracked repo

**Public repos** (persisted to `data/*.json` + shown on dashboard + emailed) are defined in two places that must stay in sync:
1. **Workflow**: `REPOS` array (in the collect step) and email loop repo list
2. **Dashboard**: `REPO_NAMES` array and the repo selector buttons in HTML

When adding a new public repo, update both files.

The email also needs it. From the email step:

It shows **one card per app**, not per repo: the `APPS` array maps a label to a traffic repo and a downloads repo (`label|traffic_repo|downloads_repo`). NAPLAN is one card fed by `naplan-cohort-tracker` (views/clones/stars/referrers) and `naplan-cohort-tracker-releases` (downloads/update checks). When adding a repo, add it to `REPOS` in the collect step, to `APPS` here, and to the dashboard.

## Rules the email follows (keep them)

- **Views/clones show the latest COMPLETE day GitHub has published, labelled with its date** (`latest_day()`), never "yesterday". GitHub's traffic feed lags 1–2 days; the old email read `.date == YESTERDAY` and silently showed 0 on lag days.
- **Per-version download deltas** (`asset_window()`) compare the latest `asset_history` snapshot with the latest snapshot on/before the cutoff, keyed by `tag|name`. Snapshots written before 2026-09-22 have no `tag`; they are matched by name only, and if names repeat (bulk-pdf) the function returns no baseline and the email falls back to the plain history total with "per-version split not available yet". This clears itself as tagged history accrues (yesterday from 2026-09-23, 7-day window from 2026-09-29).
- **Update checks** deltas (`checks_window()`) return empty, shown as "not enough history yet", when either side predates the field. Never 0.
- **Negative daily delta** is reported as "GitHub revised the total down by N", not as a red loss.
- **A one-day jump of 15+** is orange "unusually large, likely a crawler" and adds "- check for crawler" to the subject.
- **"Yesterday" wording** is only used when the previous snapshot really is yesterday's; otherwise "since <date>" / "Since last report".

## Common commands

```bash
# Check a change end to end, offline (YAML, failed-fetch guard, email build,
# warning banner). About 10 s, no API calls, no mail. The verify skill
# (.claude/skills/verify) runs this, then looks at the email and dashboard.
scripts/verify.sh

# Trigger manual data collection
gh workflow run collect-stats.yml --repo mrdavearms/repo-stats

# Check recent Action runs
gh run list --repo mrdavearms/repo-stats --limit 5

# Validate workflow YAML (no yamllint/pyyaml on this machine; ruby is present)
ruby -ryaml -e "YAML.load_file('.github/workflows/collect-stats.yml'); puts 'OK'"
```

Run logs and data counts: *Common Tasks* in the reference doc.

## Where the detail lives

[docs/PROJECT_REFERENCE.md](docs/PROJECT_REFERENCE.md), with these sections:

- **Architecture**: the workflow, data files, dashboard and email.
- **Tracked repos**: the history of the email-only mode and how to restore it for a private repo.
- **Data shapes**: `traffic.json` and `releases.json` fields; update checks and why Bulk PDF's are measurable only from v2.17; which assets count as downloads and why old totals stay inflated; Locker Manager's assets and update-check quirks. Read before changing any metric.
- **Dashboard features** and **Email report layout**, including the offline email test.
- **Things to watch out for**: crawler sweeps, why Mac counts are least trustworthy, traffic lag, clone counts, Pages caching.
- **Common tasks**: the full command list.
