---
name: verify
description: End-to-end offline check of a Repo Stats change before saying it is done. Use after any change to .github/workflows/collect-stats.yml (collect step, email step, regexes, APPS/REPOS lists) or to index.html, and whenever Dave asks to verify, test or prove a change works. Runs scripts/verify.sh (YAML, failed-fetch guard, email build, warning path), then looks at the built email and the dashboard in the built-in browser and reports the evidence. No GitHub API calls, no mail, no Actions minutes.
---

# Verify a Repo Stats change offline

The email is the main product, and its faults are silent: a shell error inside the email step still exits 0 and still sends a (wrong) email. So "the workflow ran" or "exit 0" is not evidence. The evidence is the checks below plus looking at what was built.

## 1. Run the script

```bash
scripts/verify.sh
```

About 10 seconds. It reads both steps and the job-level `INSTALLER_REGEX` / `UPDATER_REGEX` straight from the workflow file, so it tests the file as it is now, and it never calls GitHub or Gmail (`curl` is stubbed). Evidence goes to `.verify/` (git-ignored).

| Check | Fails when |
| --- | --- |
| Workflow YAML loads | the file is not valid YAML (often a line starting with a colon in a `run:` block) |
| Guard | with every fetch failing, `data/traffic.json` or `data/releases.json` changes, or no warnings are logged ("absence of data is never zero") |
| Email | the run log shows `unbound variable`, `jq: error`, `syntax error` and similar; no email is built; the send is not reached; or the text contains NaN / null / undefined |
| Warning path | fed the guard's warnings, the subject lacks "data incomplete" |

Exit 0 means all passed, 1 means a check failed. Read the output; a FAIL line names the cause.

The script runs against the data in your working copy. Run `git pull --rebase` first, because the bot commits new data every day.

## 2. Look at what was built

1. Start the `dashboard` preview (`preview_start` with name `dashboard`; it serves the repo root on port 8765).
2. Open `http://localhost:8765/.verify/email/email.html` and take a screenshot. Check the at-a-glance box, one card per app in `APPS`, and the legend. If the change touched one app or one figure, find it and say what it shows.
3. Open `http://localhost:8765/.verify/email-warn/email.html` and confirm the orange "Some data is incomplete today" banner is at the top.
4. If `index.html` changed, open `http://localhost:8765/`, read the console (errors only), confirm the charts drew (`document.querySelectorAll('canvas').length` is 4 on the All view), and click the repo or range buttons the change touched.

"Last updated" on the dashboard is the newest page-view day, which lags GitHub by 1 to 2 days. That is not a fault.

## 3. Changes the script cannot see

Say so in the report when the change touches these:

- **Per-version download deltas** (`asset_window()`): today's data may show no new downloads, so those lines go untested. To exercise them, after a script run, edit the copy `.verify/email/data/releases.json`: duplicate the last `asset_history` entry, date it yesterday, and subtract a few counts from the earlier one. Then re-run only the email step in that folder, with the same stub the script uses:

  ```bash
  cd .verify/email && INSTALLER_REGEX='<from the workflow>' UPDATER_REGEX='<from the workflow>' GMAIL_ADDRESS=offline@example.invalid GMAIL_APP_PASSWORD=x GH_TOKEN=x TOKEN_DAYS_LEFT=90 TOKEN_EXPIRY_DATE=2099-01-01 TOKEN_WARNING=false bash -c 'curl() { return 0; }; source ./email_step.sh' && sed '1,/^\r\{0,1\}$/d' email.txt > email.html
  ```

  Then look at `http://localhost:8765/.verify/email/email.html` again.

  Never edit the real `data/` files for this.
- **The live run**: real API responses, the token expiry check and Gmail delivery. Only a real run tests those. Pushing to `main` needs Dave's approval; after that, `gh workflow run collect-stats.yml --repo mrdavearms/repo-stats` and `gh run watch <id> --repo mrdavearms/repo-stats --exit-status`.

## 4. Report

Report only what this turn's tool output shows:

```
Verify (offline), <date>, data as of <newest stars date in data/traffic.json>
Script: PASSED | FAILED (<the FAIL lines>)
Email subject: <subject>
Email look: <what the screenshot showed, including the part the change touched>
Warning email: banner shown | not shown
Dashboard: <console errors, charts, what was clicked> | not changed
Not covered: <e.g. live API run, Gmail delivery, per-version deltas>
Verdict: PASSED | FAILED
```

If the verdict is not PASSED, the change is not done. Say what failed and stop.
