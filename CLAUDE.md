# CLAUDE.md

repo-bootstrap: a bootstrap for new and existing repos, currently the Claude Code setup.
`bin/bootstrap-repo` copies `template/` (CLAUDE.md, CODEOWNERS, settings baseline, `.gitignore` lines), plus
the opt-in `hooks/` and `agents/`, into a target repo and merges the settings; it never commits, pushes or
contacts the network. `bin/configure-repo` applies a GitHub repo-settings baseline through `gh` (dry run unless
`--apply`). Bash and `jq` only.

## Commands

```bash
tests/smoke-test.sh                    # full smoke test (runs bootstrap-repo against throwaway repos)
bash tests/configure-repo-test.sh      # configure-repo against a stub gh (no network)
bash -n bin/* hooks/*.sh               # syntax check
```

The smoke test writes under `$TMPDIR` (override with `SMOKE_TMPDIR`) and removes it on exit. It
needs `jq`; the lint-ruby probe is skipped when `rubocop` is missing.

## Architecture

- `bin/bootstrap-repo`: the entry point for copying the template; its hook and agent lists, and the placeholders it fills.
- `template/`: files copied into target repos (`CLAUDE.md`, `.claude/settings.json`, `.github/CODEOWNERS`, and the opt-in `--ci` files
  `.github/workflows/ci.yml` and `.github/dependabot.yml`).
- `bin/configure-repo`: the only script that contacts GitHub (through `gh`; `GH` overrides the binary). Dry run unless `--apply`.
- `tests/fixtures/gh-stub`: the stub `gh` for `tests/configure-repo-test.sh`. `gh api <path>` prints
  `$STUB_DIR/<path, / as __>.json`; `gh api -X <METHOD> <path>` logs to `calls.log`, saves the body and prints `{}`. It is
  stateful: PUT overwrites an existing fixture with the body, and POST appends the body to an existing list fixture
  with id 1000+n (plus a `<path>__<id>.json` detail fixture). Keep it in step with the API calls `configure-repo` makes.
- `hooks/`: opt-in hook scripts, installed as `.claude/hooks/` and registered by `bootstrap-repo`.
- `agents/`: opt-in subagents. `tests/`: `smoke-test.sh` (bootstrap-repo) and `configure-repo-test.sh` (configure-repo). `README.md`: user-facing docs.

## Gotchas

- The `{{PLACEHOLDER}}`s in `template/`, `agents/security-reviewer.md` and two hooks are intentional;
  the owner fills them in the target repo. `block-generated-files.sh` and `docs-drift.sh` are inert
  until filled (`lint-ruby.sh` and `syntax-check-shell-ruby.sh` have none).
- `bootstrap-repo` fills `PROJECT_NAME`, `OWNER`, `PURPOSE`, `CONTRIBUTING_DOC`, `HOOK_SUMMARY` (only with
  `--hooks`) and `TEST_COMMAND` (`--ci` only) in `template/`, and `PROJECT_NAME` in
  `agents/security-reviewer.md`; the rest (for example `SECURITY_DOC`) are listed as unfilled after a
  run. Keep that, its hook and agent lists and the README in sync when adding or renaming a hook, agent or
  placeholder (and extend the smoke test). `HOOK_SUMMARY` reads line 2 of each hook script
  (`# <Event> hook: <one-line description>.`), so keep that line complete on one line.
- Personal or user-scope rules do not belong here; see the README's "What belongs at user scope instead".
- Hooks read the tool call as JSON on stdin and exit quietly without `jq`.
- The default branch is `main`; changes go through PRs.

## Claude Code setup

`.claude/settings.json` is for working on this repo, not the payload (that is `template/.claude/`).
Its PostToolUse hook dogfoods `hooks/syntax-check-shell-ruby.sh` directly rather than a copy under
`.claude/hooks/`.

Changes to `.claude/`, `CLAUDE.md`, `hooks/`, `bin/` and `template/` run or steer Claude Code on the
machine of whoever opens the repo, or ship into other repos, so `.github/CODEOWNERS` routes them to the
maintainer. When reviewing an outside PR that touches them, read the diff first
(`gh pr diff <number> -- .claude CLAUDE.md hooks bin template`) before checking the branch out and
starting Claude Code there.
