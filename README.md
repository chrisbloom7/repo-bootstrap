# repo-bootstrap

Scripts and templates that set up a repository to work well with [Claude Code](https://claude.com/claude-code)
and apply a consistent set of GitHub repository settings. They work on new and existing repos.

`bin/bootstrap-repo` copies these into a target repo:

- a `CLAUDE.md` skeleton for project instructions,
- a CODEOWNERS file that routes review of the files that steer Claude Code (`CLAUDE.md`, `.claude/`, hooks)
  to a named owner,
- a baseline `.claude/settings.json`,
- optional hooks (for example a Ruby linter and a shell/Ruby syntax check), and
- an optional security-reviewer subagent.

It fills in what it can from local information. It never commits, pushes or contacts the network.

`bin/configure-repo` separately applies a baseline of GitHub repository settings (merge methods, workflow
token permissions, branch and tag rulesets and more) through the `gh` CLI. It is a dry run unless you pass
`--apply`.

This is an opinionated baseline built around the author's own workflow, not a neutral standard. In
particular, `configure-repo` applies strict settings (merge commits only, signed commits, code-owner
review, a required `ci-gate` check) that you cannot change with a flag. Read "Configure the repo on
GitHub" before running it with `--apply`. To use a different baseline, fork the repo and edit `template/`
and `bin/configure-repo`.

## Who is this for

Anyone who starts or inherits repos often and wants each one to begin with the same Claude Code setup
(a `CLAUDE.md`, a settings baseline, review routing for the files that steer Claude Code) and the same
GitHub repository settings, without copying files by hand. It is written for a Bash-and-`jq` workflow
and for one maintainer's preferences, so expect to fork it if yours differ.

## Apply it

```bash
bin/bootstrap-repo <target-repo> [--hooks lint-ruby,syntax-check,block-generated,docs-drift] \
  [--agents security-reviewer] [--owner @name] [--purpose "<text>"] \
  [--contributing-doc <path-or-url>] [--ci [--test-command "<cmd>"]] [--force]
```

- Copies `template/` and the selected `hooks/` into the target. No agent is installed unless asked:
  `--agents security-reviewer` adds `.claude/agents/security-reviewer.md` (comma-separated, so more
  agents can be added later).
- Fills `{{PROJECT_NAME}}` (from the directory name), `{{OWNER}}` (from `--owner`), `{{PURPOSE}}` (from
  `--purpose`, without the final period), `{{CONTRIBUTING_DOC}}` (from `--contributing-doc`, a path or
  URL) and `{{HOOK_SUMMARY}}` (a bullet list of the hooks selected with `--hooks`: name, event and the
  description from line 2 of the hook script, `# <Event> hook: <description>.`, so a new hook needs no
  second edit). Text passed to `--purpose` and `--contributing-doc` is inserted literally (`/`, `&`,
  `\`, quotes and newlines are safe). Without `--hooks`, `{{HOOK_SUMMARY}}` stays in place.
  These values go only into a `CLAUDE.md` created by this run; an existing one is never edited (use
  `--force` to overwrite it).
- Registers the selected hooks in `.claude/settings.json`. With no `--hooks` you get no hooks.
- Merges into an existing `.claude/settings.json` instead of skipping it: every existing key is kept,
  `permissions.allow` gets the template entries it lacks (existing first, deduped), and each selected
  hook is appended to its event only if the same command is not already registered. Nothing existing
  is removed or reordered, the write is atomic (temp file, `jq empty`, then `mv`), and a second run
  changes nothing. If the file is not valid JSON the script refuses and changes nothing.
- Opt-in `--ci` installs a CI skeleton: `.github/workflows/ci.yml` (runs on pull requests and pushes to
  `main`, read-only permissions, SHA-pinned actions, a `test` job and an aggregate `ci-gate` job to
  require in branch protection) and `.github/dependabot.yml` (weekly, grouped `github-actions`
  updates). `--test-command "<cmd>"` fills `{{TEST_COMMAND}}` in `ci.yml` (one line, inserted literally)
  and needs `--ci`; without it the placeholder stays and is listed as unfilled.
- Appends `/.claude/settings.local.json`, `CLAUDE.local.md` and `/.remember/` to `.gitignore` only if missing.
- Skips other existing files unless `--force`.
- Prints what it created, skipped and merged (versus already present). It ends with an
  `UNFILLED PLACEHOLDERS (n)` list of `file:line: {{NAME}}` entries and an `ACTION NEEDED` line with
  an `rg` command to find them again. It never runs `git commit` or `git push` and writes nothing
  outside the target. It needs `jq`.

Here is a real run against a fresh `git init` repo (paths shortened, empty lists omitted):

```text
$ bin/bootstrap-repo my-app --owner @octocat --purpose "A demo app" \
    --hooks lint-ruby,syntax-check --ci --test-command "bundle exec rspec"
Created:
  CLAUDE.md
  .github/CODEOWNERS
  .github/workflows/ci.yml
  .github/dependabot.yml
  .claude/hooks/lint-ruby.sh
  .claude/hooks/syntax-check-shell-ruby.sh
  .claude/settings.json
  .gitignore (lines appended)
Merged into .claude/settings.json:
  hook lint-ruby (PostToolUse)
  hook syntax-check (PostToolUse)
Agents installed: none (opt in with --agents security-reviewer)
Nothing was committed or pushed. Review with: git -C my-app status

UNFILLED PLACEHOLDERS (8), as file:line: placeholder
  CLAUDE.md:12: {{SETUP_COMMAND}}
  CLAUDE.md:13: {{TEST_COMMAND}}
  CLAUDE.md:14: {{LINT_COMMAND}}
  CLAUDE.md:19: {{ENTRY_POINT}}
  CLAUDE.md:20: {{DIRECTORY_LAYOUT}}
  CLAUDE.md:24: {{GENERATED_FILES_NOTE}}
  CLAUDE.md:25: {{COMPATIBILITY_NOTE}}
  CLAUDE.md:7: {{CONTRIBUTING_DOC}}
ACTION NEEDED: replace each placeholder above by hand; list them again with: rg -n '\{\{[A-Z_0-9]+\}\}' CLAUDE.md .github .claude
```

| Option | Script | Event | Notes |
| --- | --- | --- | --- |
| `lint-ruby` | `lint-ruby.sh` | PostToolUse | `rubocop -a`; needs `.rubocop.yml` |
| `syntax-check` | `syntax-check-shell-ruby.sh` | PostToolUse | `bash -n` / `ruby -c` |
| `block-generated` | `block-generated-files.sh` | PreToolUse | set `PROTECTED` and `HINT` at the top |
| `docs-drift` | `docs-drift.sh` | Stop | set `WATCH_REGEX` and `DOCS_CMD` at the top |

Hooks read the tool call as JSON on stdin, exit 0 quietly when `jq` or their tool is missing, and exit
2 with a message on stderr when something needs fixing. `block-generated` and `docs-drift` do nothing
until their `{{...}}` variables are filled in.

JSON cannot carry comments, so the baseline `.claude/settings.json` is just an empty allowlist
(`"permissions": {"allow": []}`). Add the project's read-only and test commands there, for example
`"Bash(bundle exec rspec *)"`.

## Configure the repo on GitHub

```bash
bin/configure-repo <owner/repo> [--apply] [--tags] [--bypass-pr] [--sha-pinning] [--skip <step>[,<step>...]] [--backup-dir <dir>]
```

This is the only script here that contacts GitHub. It is a **dry run unless `--apply`**: it prints what
it would change and sends no write. It needs `jq` and an authenticated `gh` with admin rights on the
repo, and exits 64 on usage errors. It is idempotent: it reads the current state and changes only the
differences, so a second run reports no changes (the header, any `skipped:` lines and any `SKIP ci-gate`,
`SKIP branch ruleset` or `note: ruleset … enforcement is …` lines still print).

What it applies:

- Repo settings: merge commits only (squash and rebase off) and `delete_branch_on_merge`.
- Actions: the default workflow token is read-only and "can approve pull requests" is off.
- Secret scanning and push protection, on public repos only.
- A ruleset on the default branch (see Safety for which existing rulesets are edited): block deletion and non-fast-forward, require a pull request (0
  approvals, merge commits only, code-owner review), require signed commits and require the `ci-gate`
  check.

Flags:

- `--apply`: send the changes (otherwise dry run).
- `--tags`: also create a `release tags` ruleset for `v*` (blocks deletion, non-fast-forward and update)
  when the repo has no tag ruleset.
- `--bypass-pr`: turn existing bypass actors with mode `always` (except deploy keys) into `pull_request`
  mode, so they can bypass only through a pull request. On the default-branch ruleset it creates, its
  default bypass actor (repository admins) gets `pull_request` mode instead of `always`.
- `--sha-pinning`: set `sha_pinning_required` so workflows must pin actions to a full commit SHA. It
  sends the current `enabled` and `allowed_actions` back with it; this was verified live on
  `chrisbloom7/repo-bootstrap` (2026-11-16), where `allowed_actions` stayed `all`.
- `--skip <step>[,<step>...]`: leave steps out of this run (comma-separated, or repeat the flag). Steps:
  `merge-settings` (merge-method settings), `delete-branch` (`delete_branch_on_merge`), `workflow-token`,
  `security`, `sha-pinning` (wins over `--sha-pinning`), `branch-ruleset` and `tag-ruleset`. A skipped step
  makes no reads or writes of its own and prints `skipped: <step>`; an unknown step exits 64.
  `--skip branch-ruleset` also makes `--bypass-pr` have no effect on the default-branch ruleset. A repo
  whose `develop`-to-`main` release PRs need `develop` kept, and whose one ruleset already covers both
  branches, takes `--skip delete-branch,branch-ruleset`.
- `--backup-dir <dir>`: where backups go; the default is `${XDG_CACHE_HOME:-$HOME/.cache}/repo-bootstrap`.

Safety:

- `ci-gate` is required only once a `ci-gate` check run has succeeded on the default branch; requiring
  it earlier would block every PR. Until then the ruleset is created or updated without it, with a
  `SKIP ci-gate` note, and a later run adds it.
- Only a branch ruleset that targets exactly the default branch (`~DEFAULT_BRANCH` or
  `refs/heads/<default>` and nothing else, not excluding it) is edited in place. Anything broader
  (`~ALL`, globs, mixed lists) or excluding the default branch is left untouched and gets its own
  dedicated `main` ruleset next to it. With no such ruleset it creates `main`; with exactly one it
  merges the baseline into it, keeping every other rule and parameter; with two or more it skips and
  changes nothing. A ruleset whose conditions cannot be read aborts the run.
- A failed read, or a ruleset whose rules cannot be read (for example a token without admin rights),
  aborts without making any further change (anything applied earlier in the run stays applied).
- Before the first change, `--apply` saves the repo settings JSON, and each ruleset's JSON before it is
  updated, under `<backup-dir>/<owner>__<repo>/` as `repo-before-<UTC time>-<pid>.json` and
  `ruleset-<id>-before-<UTC time>-<pid>.json`. Files are never overwritten, so a re-run keeps the earlier
  backups. The workflow-token and actions-permissions state is not backed up. After writing a ruleset it
  re-reads it, and on a mismatch prints `VERIFY FAILED` and exits 1 once the remaining steps finish.

Order for a new repo: run `bin/bootstrap-repo --ci`, merge a PR so `ci-gate` goes green on the default
branch, then run `bin/configure-repo --apply`. Run it earlier and the ruleset is created without the
required check; re-run it once `ci-gate` has passed.

## Personal editor or style checks

Personal editor or style checks (for example a hook that enforces a Markdown editor quirk) belong in
user-scope settings, not in this template.

## What belongs at user scope instead

Keep personal preferences out of this template and in your own user-level Claude Code files
(`~/.claude/CLAUDE.md` and `~/.claude/rules/`): how you handle git worktrees, your commit, push and PR
workflow, how you run parallel agents, and your writing and markdown style. The template holds only
repo-level facts that every contributor shares: commands, architecture, gotchas, hooks and review routing.

## Security note

Hooks and `CLAUDE.md` in a repo run or steer Claude Code on the machine of anyone who opens it with
the project trusted, so a malicious PR that edits `.claude/` can execute code on a reviewer's machine.
CODEOWNERS routes those paths to the owner, but it only blocks a merge if branch protection requires
code-owner review. Enable that rule, and read `.claude/` diffs (`gh pr diff`) before checking out an
outside branch.

## Tests

`tests/smoke-test.sh` applies the template to a temp repo under the session scratchpad (override with
`SMOKE_TMPDIR`), then checks files, JSON validity, `bash -n`, hook exit codes, idempotence, merging into an
existing `settings.json` (including refusing invalid JSON), opt-in agents, placeholder filling
(`--purpose` with awkward text, the hook summary, re-run idempotence, argument errors), and that git history is
untouched. The `lint-ruby` probe runs only when `rubocop` works from a plain bash shell.

`tests/configure-repo-test.sh` runs `bin/configure-repo` against a stub `gh` (`tests/fixtures/gh-stub`,
passed in through `GH`), so it never touches the network. It covers dry run versus `--apply`,
idempotence, the `ci-gate` and ruleset safety cases, backups and argument errors.

## Releases

To cut a versioned release of a project, use the `chrisbloom7-development:release` skill from the
`ai-tools` plugin. It is not part of this template.

## Out of scope (follow-ups)

- A Rails and `wt` (Worktrunk) variant, including `.config/wt.toml` hooks and the Rails rubocop
  hook.
- Plugin-based skills (shared skills delivered through a plugin instead of copied files).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for how to run the tests and what belongs in the template. Please
follow the [Code of Conduct](CODE_OF_CONDUCT.md). For help see [SUPPORT.md](SUPPORT.md), and report
security problems as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE).
