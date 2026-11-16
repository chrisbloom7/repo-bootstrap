# CLAUDE.md

ai-project-template: a Claude Code project template. `bin/apply-template` copies `template/` (CLAUDE.md,
CODEOWNERS, settings baseline, `.gitignore` lines), plus the opt-in `hooks/` and `agents/`, into a target
repo and merges the settings. Bash and `jq` only; it never commits or pushes.

## Commands

```bash
tests/smoke-test.sh                    # full smoke test (runs apply-template against throwaway repos)
bash -n bin/apply-template hooks/*.sh  # syntax check
```

The smoke test writes under `$TMPDIR` (override with `SMOKE_TMPDIR`) and removes it on exit. It
needs `jq`; the lint-ruby probe is skipped when `rubocop` is missing.

## Architecture

- `bin/apply-template`: the only entry point; its hook and agent lists, and the placeholders it fills.
- `template/`: files copied into target repos (`CLAUDE.md`, `.claude/settings.json`, `.github/CODEOWNERS`).
- `hooks/`: opt-in hook scripts, installed as `.claude/hooks/` and registered by `apply-template`.
- `agents/`: opt-in subagents. `tests/`: the smoke test. `README.md`: user-facing docs.

## Gotchas

- The `{{PLACEHOLDER}}`s in `template/`, `hooks/` and `agents/` are intentional; they are filled in the
  target repo. Hooks stay inert until filled.
- `apply-template` fills `PROJECT_NAME`, `OWNER`, `PURPOSE`, `CONTRIBUTING_DOC` and `HOOK_SUMMARY`; keep
  that, its hook and agent lists and the README in sync when adding or renaming a hook, agent or
  placeholder (and extend the smoke test). `HOOK_SUMMARY` reads line 2 of each hook script
  (`# <Event> hook: <one-line description>.`), so keep that line complete on one line.
- Personal or user-scope rules do not belong here; see the README's "What belongs at user scope instead".
- Hooks read the tool call as JSON on stdin and exit quietly without `jq`.
- The default branch is `main`; changes go through PRs.
