# Repo Stats: project reference

Detail moved word for word from CLAUDE.md on 2026-12-11. CLAUDE.md keeps the rules every session needs; this file keeps the rest. Sections that CLAUDE.md now carries in full (secrets, the email rules, the NAPLAN two-repo decision, the main silent traps) are not repeated here.

## Architecture

- **Single workflow** (`.github/workflows/collect-stats.yml`) — pure bash/curl/jq, no external Actions beyond `actions/checkout@v5`. Runs daily at 06:17 UTC via cron (off the hour to avoid GitHub schedule delays) + manual `workflow_dispatch`.
- **Two JSON data files** (`data/traffic.json`, `data/releases.json`) — the "database". The Action reads, merges, deduplicates, and commits them back. Git history is the backup.
- **Single HTML dashboard** (`index.html`) — vanilla HTML/CSS/JS + Chart.js from CDN. No npm, no framework, no build.
- **HTML email** — sent after each collection run via Gmail SMTP (curl). Dark themed with card layout.

## Tracked Repos

**Private / email-only repos:** there are currently none. This project previously supported an email-only mode (used for `naplan-cohort-tracker` while it was private) via a dedicated block in the "Send daily email summary" step that fetched stats fresh at send time and persisted nothing, keeping the repo off the public dashboard and out of git. That block was removed on 2026-07-14 when NAPLAN went public and was promoted to a normal tracked repo. If a genuinely private repo needs email-only tracking again, restore that pattern (fetch fresh at send time, build the row with `build_repo_row`, persist nothing) rather than adding it to the `REPOS` array — see git history for the original implementation.

## Data Shapes

### traffic.json
Each repo has: `views[]`, `clones[]`, `referrers[]`, `popular_paths[]`, `stars[]`, `forks[]`, `watchers[]`, `star_events[]`
- views/clones: `{date, total, unique}` — daily entries, sorted by date
- referrers: `{date, sources: [{referrer, count, unique}]}` — daily snapshots of top 10. NOTE: GitHub's referrers API returns the unique field as `uniques` (plural); the collector reads `.uniques` (a long-standing bug read `.unique`, recording 0 for every referrer — fixed; historical points stay 0).
- popular_paths: `{date, paths: [{path, count, unique}]}` — daily snapshots of top 10
- stars / forks / watchers: `{date, count}` — daily count. Watchers = the repo's `subscribers_count` (the real "Watch" count), NOT the API's legacy `watchers_count` (which aliases stars).
- star_events: `[{date, login}]` — one row per stargazer (when they starred + who), deduped by login. Built from the `stargazers` endpoint with the `application/vnd.github.star+json` media type, which adds `starred_at`. This is true historical star timing (not just a daily count). Stargazers of a public repo are already public, so the login is not a leak.

### releases.json
Each repo has: `releases[]` (current snapshot of all releases/assets; every asset carries `installer`, `updater` and `platform` flags written by the collector), `history[]` (`{date, total_downloads, update_checks}` — cumulative daily), `asset_history[]` (`{date, assets: [{tag, name, platform, download_count}]}` — daily per-installer-asset snapshot, filtered by `INSTALLER_REGEX`). Entries written before 2026-09-22 lack the flags, `update_checks` and the `tag`/`platform` fields; the dashboard falls back to name-based classification for those. NOTE: `bulk-pdf-extractor-and-generator` reuses the same asset file name in every release, so pre-2026-09-22 `asset_history` entries for it cannot be attributed to a version.


**Update checks.** `update_checks` is the summed `download_count` of auto-updater manifests (`latest.yml`, `latest-mac.yml`, `latest.json`). An installed copy fetches one of these every time it checks for a new version (typically each launch), so it is the best available proxy for the *active installed base*. It is a count of checks, not of machines.

**Bulk PDF's update checks are measurable only from v2.17 (released 2026-09-22).** Before that, its `check_for_update()` in `pdf_generator.py` sent a HEAD request to `github.com/.../releases/latest` (a redirect), deliberately avoiding api.github.com because a school shares one IP and would hit the 60/hour unauthenticated limit. GitHub counts that request nowhere: not in asset downloads, not in traffic views/paths (verified 2026-09-22: `/releases/latest` never appeared in its popular paths). From v2.17 the app first GETs `latest.json` via `.../releases/latest/download/latest.json` (attached by its `release.yml`), which GitHub counts as a download of that asset, and falls back to the redirect only if the manifest is missing. Consequences: (1) `has_updater` / `hasUpdater()` flips true once the collector sees v2.17's `latest.json`; before that the email and dashboard say "not measurable", never 0; (2) copies older than v2.17 stay invisible until they update, so the figure starts near zero and grows; (3) the count only ever covers the *latest* release's manifest being fetched via the `latest/download` link, which is the intended behaviour.

**Download counting (important).** `total_downloads` (and the NAPLAN email figure) counts only real **installer/package** assets — those matching `INSTALLER_REGEX` (job-level env in the workflow: `.dmg/.exe/.msi/.pkg/.appimage/.deb/.rpm/.zip`, case-insensitive). Auto-updater manifests (`latest.json`, `latest*.yml`), detached signatures (`.sig`), electron diff blockmaps (`.blockmap`) and Tauri/electron update bundles (`.tar.gz`) are **excluded** — they are fetched automatically by installed apps/CI and would otherwise inflate the count several-fold (e.g. a Tauri app with 8 assets reported 8× its real installs). `releases[]` still stores **all** assets (the dashboard's Release Assets table shows everything); only the aggregate total is filtered. The filter is defined once in `INSTALLER_REGEX` (job-level env) and applied during collection for every tracked repo; the separate NAPLAN email block that also used it was removed on 2026-07-14. Draft releases are filtered out before this stage — see "Things to Watch Out For". **One exception to the `.zip` rule:** a `.zip` with a sibling `<name>.blockmap` on the same release is electron-updater's **Mac update bundle**, not an installer, and the collector stamps it `installer: false` (like Tauri's `.app.tar.gz`). Installed Mac copies fetch it to update themselves; people download the `.dmg`. This exists for `locker-manager`; no other app's `.zip` has a blockmap sibling, so their counts are unchanged. The dashboard's `isInstaller()` fallback does not carry this rule because it only applies to data written before the flags existed, and `locker-manager` has none. Caveat: `.zip` is assumed to be an app package, so a sample-data `.zip` attached to a release would be miscounted as an install. This filter applies **going forward only** — historical `history[]` points collected before the fix remain inflated and are not recomputed (per-asset history was never stored, so they can't be reconstructed without fabricating data). Expected one-time artefact: on the first run after the fix, the corrected (lower) total replaces the inflated one, so the dashboard's "since yesterday" download trend shows a transient negative delta for ~1–2 days (e.g. student-doc-redactor 159 → 134). This is the metric correction, not lost downloads.

### Locker Manager (added 2026-10-10)

`locker-manager` is one repo (source and downloads, like Doc Redactor): Electron + electron-builder, draft-first releases that its own `release.yml` publishes after verifying the assets. Every 0.x release is a GitHub **pre-release**; the collector counts pre-releases (only drafts are excluded). Assets per release: `Locker-Manager-Setup-<v>.exe` (Windows installer, x64 + arm64), `Locker-Manager-<v>-universal.dmg` (Mac installer), `Locker-Manager-<v>-universal.zip` (Mac update bundle, not counted, see above), two `.blockmap`s, and `latest.yml` / `latest-mac.yml` (update checks). Its download page (`site/download/`) offers only the `.exe` and `.dmg`.
- Update checks are measurable from its first release, and every `asset_history` entry carries a tag, so per-version figures work from day one (none of Bulk PDF's gaps).
- The app checks for updates at launch **and every 4 hours while open**, so its update checks per computer run higher than the other apps'. Compare it with itself over time, not with the other apps.
- Its `rollout.yml` (staged rollout) re-uploads `latest.yml` / `latest-mac.yml` with `--clobber`, which replaces the asset and resets its download count to 0. Expect a "revised down" day in update checks after each rollout change. Installer counts are unaffected.

## Dashboard Features

- Repo selector (All / individual) and date range filter (7d / 30d / 90d / All)
- 8 summary cards with trend indicators (installer downloads with a burst-adjusted "≈ N excluding bursts" note, update checks, views, unique visitors (daily sum), clones, stars, forks, watchers)
- 4 charts (new downloads per day as stacked bars with suspected bursts in red, cumulative downloads, views, clones)
- 6 tables (downloads by version with Windows/Mac split + update checks, suspected automated bursts, referrers, popular paths, release assets with a type column, recent stars)
- A plain-English "What these numbers can and cannot tell you" section at the foot of the page
- CSV export button (respects current filters; includes forks/watchers columns)
- Dark mode, mobile responsive

## Email Report layout

Layout, top to bottom:
- **Warning banner** (orange) if any fetch failed today or an app's newest page-view day is 4+ days old. The subject gets "- data incomplete".
- **At a glance**: yesterday's installer downloads across all apps with a Windows/Mac split, the 7-day figure, 7-day update checks, and a count of flagged jumps. The subject line carries the yesterday figure.
- **Per app**: stars/forks/watching; three cards **Views (date)**, **Clones (date)**, **Downloads (all-time)** with the change since the previous snapshot; then **New downloads** (yesterday, per version and platform, e.g. "v1.9.2 Windows ×2, v1.9.2 Mac ×1", plus update checks), **Last 7 days** (downloads with Windows/Mac split and top versions; update checks; views/unique/clones; views trend vs last week), **All-time** (downloads with platform split, update checks, views), **Where visitors came from (14d)** (top 5 referrers with unique counts), **Release pages (14d)** (views/unique of `/releases*` paths = people who went looking for the download) and **Top pages**.
- **Legend** explaining what downloads, update checks, views/clones and referrers do and do not mean.

**Offline test** (no mail, no API): `scripts/verify.sh` builds the email from a copy of `data/` with `curl` stubbed and saves it as `.verify/email/email.html`. The verify skill (`.claude/skills/verify/SKILL.md`) says how to look at it and how to exercise the per-version deltas (clone the last `asset_history` entry as yesterday with a few counts subtracted).

## Things to Watch Out For

- **Download counts are fetches, not people, and crawlers sweep the installers.** GitHub has no unique-downloader figure. The count includes a person downloading twice, a Windows copy auto-updating (both electron-updater and the Tauri updater fetch the full installer), and security scanners / crawlers. Confirmed crawler sweeps: 2026-05-27/28 (+92 on one 600 MB Doc Redactor .dmg and +42 on one Bulk PDF .dmg, same two days) and 2026-07-10 (every Bulk PDF Mac .dmg back to v2.7 gained exactly +1 in one day). The dashboard's burst rule (day gains ≥ 15 AND ≥ 8× the repo's median active day, `detectBursts()` in `index.html`) flags these and the Downloads card shows a total with each burst day replaced by a typical day. The rule is a heuristic: a genuine launch day would be flagged too, which is why it says "suspected". GitHub also revises counts downwards occasionally (e.g. 155 → 148 on 2026-05-28), which shows as a negative day.
- **Mac download counts are the least trustworthy.** Both crawler sweeps hit `.dmg` files only. As of 2026-09-22 Mac counts were 182 of 301 for Doc Redactor and 103 of 160 for Bulk PDF; Windows counts (119 and 57) and NAPLAN's (75 Windows / 9 Mac) look like people.
- **Clone counts include your own git pulls/fetches.** The "unique" count is more meaningful for external interest.
- **Don't put colons at the start of lines in workflow `run:` blocks** — YAML interprets them as mapping keys. Use `printf` instead.
- **Views/clones lag GitHub's API by ~1–2 days**, so the newest `views`/`clones` date is normally a couple of days behind today's `stars`/`forks`/`watchers` date (those are written with `$TODAY` every run). This is GitHub's traffic pipeline, not a collection bug.
- **GitHub Pages CDN caches** for 1-2 minutes after a push. Hard-refresh if the dashboard seems stale.

## Common Tasks

```bash
# Trigger manual data collection
gh workflow run collect-stats.yml --repo mrdavearms/repo-stats

# Check recent Action runs
gh run list --repo mrdavearms/repo-stats --limit 5

# View logs for a run
gh run view <run-id> --repo mrdavearms/repo-stats --log

# Count collected data points
jq '.["bulk-pdf-extractor-and-generator"].views | length' data/traffic.json

# Validate workflow YAML (no yamllint/pyyaml on this machine; ruby is present)
ruby -ryaml -e "YAML.load_file('.github/workflows/collect-stats.yml'); puts 'OK'"

# Watch a run to completion (non-zero exit if it fails)
gh run watch <run-id> --repo mrdavearms/repo-stats --exit-status

# Offline end-to-end check (YAML, failed-fetch guard, email build, warning
# banner). No API calls, no mail. Evidence in .verify/ (git-ignored).
# Replaces the old hand recipe, which missed the job-level INSTALLER_REGEX /
# UPDATER_REGEX and so could "pass" with unbound-variable errors.
scripts/verify.sh
```

## Original wording of the rewritten sections

The opening of the old CLAUDE.md, replaced by a shorter summary. Its other sections were moved above or kept in CLAUDE.md unchanged.

# Repo Stats — Project Instructions

## What This Is

A self-hosted GitHub Pages dashboard tracking traffic (views, clones, referrers, paths), release downloads, and star counts for five public repos (`bulk-pdf-extractor-and-generator`, `student-doc-redactor`, `naplan-cohort-tracker`, `naplan-cohort-tracker-releases`, `locker-manager`). No backend, no database, no build step. The PAT still needs `repo` scope — GitHub's traffic API requires it even for public repos. (Historical note: `naplan-cohort-tracker` used to be a private, email-only repo handled by a dedicated block that fetched fresh at send time and never persisted; it went public and was promoted to a normal tracked repo on 2026-07-14, so it now persists history and appears on the dashboard like the others.)

Old headings that no longer appear as headings, including the bold label **Rules the email follows (keep them):** (now a heading in CLAUDE.md): `## Architecture` (kept here), `## Key Design Decisions`, `## Tracked Repos`, `## Email Report`, `## Things to Watch Out For`, `## Common Tasks` (kept here). Their bullets now sit under *Do not re-propose*, *Silent traps*, *Branches and the bot*, *Adding a tracked repo* and *Rules the email follows* in CLAUDE.md.
