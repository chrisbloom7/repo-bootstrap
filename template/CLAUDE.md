# CLAUDE.md

<!-- Fill every {{...}} (bootstrap-repo fills PROJECT_NAME, PURPOSE and CONTRIBUTING_DOC when given, and
HOOK_SUMMARY with --hooks). Optional sections: Architecture, Gotchas and Claude Code setup. Delete any
that do not apply, including Claude Code setup if no hooks were installed. -->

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

Hooks need `jq` to do anything: they exit quietly without it, or without the tool they wrap. The repo itself works without them.

Changes to `.claude/` (hooks, agents and the allowlist) and to this file run or steer Claude Code on
the machine of whoever opens the repo, so `.github/CODEOWNERS` routes them to the maintainer. When
reviewing an outside PR that touches them, read the diff first (`gh pr diff <number> -- .claude
CLAUDE.md`) before checking the branch out and starting Claude Code there.
