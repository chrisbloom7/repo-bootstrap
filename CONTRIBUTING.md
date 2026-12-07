# Contributing

Thanks for your interest in contributing to repo-bootstrap.

## Before you start

- **Bugs:** search existing issues, then open one with steps to reproduce, what you expected and what
  happened.
- **Features and larger changes:** open an issue or a discussion first so we can agree on the approach
  before you spend time on a pull request. This is an opinionated baseline built around the maintainer's
  own workflow, so a change that makes it more configurable or more neutral may not fit; forking is
  encouraged for that.
- **Questions:** use [Discussions](https://github.com/chrisbloom7/repo-bootstrap/discussions) rather than
  an issue.

By participating you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Development setup

The scripts are Bash and need `jq`; there is nothing to install. The CI lint step also runs `shellcheck`.

Run these from the repo root before opening a pull request:

```bash
bash tests/smoke-test.sh               # runs bin/bootstrap-repo against throwaway repos
bash tests/configure-repo-test.sh      # runs bin/configure-repo against a stub gh (no network)
bash -n bin/* hooks/*.sh               # syntax check
shellcheck -x -S warning bin/* hooks/*.sh tests/*.sh tests/fixtures/gh-stub
```

Both test scripts print `ok` / `FAIL` lines and end with a pass summary. The smoke test works under
`$TMPDIR` (override with `SMOKE_TMPDIR`) and removes it on exit. The `lint-ruby` probe is skipped when
`rubocop` is missing. `configure-repo` is tested only against `tests/fixtures/gh-stub`, so no test touches
GitHub; keep the stub in step with any API call you add to `bin/configure-repo`.

When you add or rename a hook, an agent or a `{{PLACEHOLDER}}`, keep `bin/bootstrap-repo`, the README and
the smoke test in sync (see `CLAUDE.md`).

## What belongs in the template

`template/` ships into other people's repos, so it holds repo-level facts only: commands, architecture,
gotchas, hooks and review routing. Personal preferences do not belong in it. Keep those in your own
user-level Claude Code files (`~/.claude/CLAUDE.md` and `~/.claude/rules/`): how you handle git
worktrees, your commit, push and PR workflow, how you run parallel agents, and your writing and markdown
style. The README's "What belongs at user scope instead" section has the full list. A change that adds
user-scope content to `template/` will be asked to move it out.

## Sending a pull request

1. Fork the repository and create a branch from `main`.
2. Make a focused change. Keep unrelated cleanups in separate pull requests.
3. Add or update tests, and run the commands above.
4. Update the README if behavior or options change.
5. Write clear commit messages in the imperative mood ("Add X", not "Added X").
6. Open the pull request and mark it as a draft if it is not ready for review.

CI (shellcheck, the smoke test on Linux and macOS, and the `configure-repo` test) runs on pull requests
from forks only after a maintainer approves it.

Changes under `.claude/`, `CLAUDE.md`, `hooks/`, `bin/` and `template/` need the maintainer's review
through CODEOWNERS, because they run or steer Claude Code on a reviewer's machine or ship into other
repos.

## Review

I review pull requests as time allows and may ask for changes. A pull request that sits with no activity
for a while may be closed; you are welcome to reopen it.

## License of contributions

By contributing you agree that your contribution is licensed under the repository's
[MIT license](LICENSE).
