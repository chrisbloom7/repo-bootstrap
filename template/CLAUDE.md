# CLAUDE.md

<!-- Optional sections: Architecture, Gotchas and Claude Code setup. Delete any that do not apply. -->

{{PROJECT_NAME}}: {{PURPOSE}}. Read `{{CONTRIBUTING_DOC}}` before opening a PR.

## Commands

```bash
{{SETUP_COMMAND}}        # install dependencies
{{TEST_COMMAND}}         # full test suite
{{LINT_COMMAND}}         # lint
```

## Architecture

- {{ENTRY_POINT}}: public entry point.
- {{DIRECTORY_LAYOUT}}

## Gotchas

- {{GENERATED_FILES_NOTE}} (never hand-edit generated files; change the source and regenerate).
- {{COMPATIBILITY_NOTE}}
- The default branch is `main`; changes go through PRs.

## Claude Code setup

`.claude/settings.json` registers the hooks in `.claude/hooks/`:

{{HOOK_SUMMARY}}

Hooks skip quietly when a tool they need is missing. Prerequisite: `jq` (the hooks exit quietly without it).

Changes to `.claude/` (hooks, agents and the allowlist) and to this file run or steer Claude Code on
the machine of whoever opens the repo, so `.github/CODEOWNERS` routes them to the maintainer. When
reviewing an outside PR that touches them, read the diff first (`gh pr diff <number> -- .claude
CLAUDE.md`) before checking the branch out and starting Claude Code there.
