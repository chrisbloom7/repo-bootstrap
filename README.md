# repo-bootstrap

A bootstrap for new and existing repos. It covers the repo-level Claude Code setup rolled out to the pilot
repos: a `CLAUDE.md` skeleton, a CODEOWNERS file for the files that steer Claude Code, an empty-ish
`.claude/settings.json`, a few portable hooks, and an opt-in security-reviewer subagent.
`bin/bootstrap-repo` copies the pieces into a target repo and fills in what it can.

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

## Personal editor or style checks

Personal editor or style checks (for example a hook that enforces a Markdown editor quirk) belong in
user-scope settings, not in this template.

## What belongs at user scope instead

Do not restate these here; they live in `~/.claude/rules/`: worktree handling (`worktrunk.md`),
commit, push and PR workflow (`commits-and-prs.md`, `pr-conventions.md`), running parallel agents
(`parallel-agents.md`), and writing and markdown conventions (`writing-and-markdown.md`). The template
holds only repo-level facts: commands, architecture, gotchas, hooks and review routing.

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

## Releases

To cut a versioned release of a project, use the `chrisbloom7-development:release` skill from the
`ai-tools` plugin. It is not part of this template.

## Out of scope (follow-ups)

- A Rails and `wt` (Worktrunk) variant, including `.config/wt.toml` hooks and the studio-app rubocop
  hook.
- Plugin-based skills (shared skills delivered through a plugin instead of copied files).
