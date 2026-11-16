#!/usr/bin/env bash
# Smoke test for bin/bootstrap-repo. Works in a throwaway repo; never touches this repo.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH="${SMOKE_TMPDIR:-${TMPDIR:-/tmp}}"   # override with SMOKE_TMPDIR; the work dir is removed on exit
mkdir -p "${SCRATCH}"
work="$(mktemp -d "${SCRATCH}/smoke.XXXXXX")" || exit 1
trap 'rm -rf "${work}"' EXIT
fails=0
ok()   { echo "ok   - $1"; }
bad()  { echo "FAIL - $1"; fails=$((fails + 1)); }
check() { local desc="$1"; shift; if "$@" >/dev/null 2>&1; then ok "${desc}"; else bad "${desc}"; fi; }
# run_hook <script> <json> -> prints exit status; stderr kept in ${work}/err
run_hook() { printf '%s' "$2" | CLAUDE_PROJECT_DIR="${repo}" bash "$1" 2>"${work}/err"; echo $?; }

repo="${work}/demo-project"
mkdir -p "${repo}" && cd "${repo}" || exit 1
git init -q -b main
printf 'seed\n' >README.md
git add README.md && git -c user.name=t -c user.email=t@example.com commit -q -m seed
before="$(git rev-parse HEAD)"

"${ROOT}/bin/bootstrap-repo" "${repo}" --hooks lint-ruby,syntax-check,block-generated,docs-drift --agents security-reviewer --owner @someone >"${work}/run1.out" 2>&1
check "bootstrap-repo exits 0" test $? -eq 0
for f in CLAUDE.md .github/CODEOWNERS .claude/settings.json .claude/agents/security-reviewer.md \
         .claude/hooks/lint-ruby.sh .claude/hooks/syntax-check-shell-ruby.sh \
         .claude/hooks/block-generated-files.sh .claude/hooks/docs-drift.sh; do
  check "exists: ${f}" test -f "${repo}/${f}"
done
check "settings.json is valid JSON" jq empty .claude/settings.json
check "settings.json registers 4 hooks" test "$(jq '[.hooks[][].hooks[]] | length' .claude/settings.json)" = 4
check "owner filled in CODEOWNERS" grep -q '^/CLAUDE.md @someone' .github/CODEOWNERS
check "project name filled in CLAUDE.md" grep -q '^demo-project:' CLAUDE.md
check ".gitignore has settings.local.json" grep -qxF '/.claude/settings.local.json' .gitignore
check "run output lists leftover placeholders" grep -q '{{PURPOSE}}' "${work}/run1.out"
# {{HOOK_SUMMARY}} is filled from the installed hooks (names, events, header comments).
check "--hooks run: HOOK_SUMMARY filled" test "$(grep -c '{{HOOK_SUMMARY}}' "${repo}/CLAUDE.md")" = 0
check "HOOK_SUMMARY lists all 4 hooks as bullets" test "$(grep -c '^- `[a-z-]*` (' "${repo}/CLAUDE.md")" = 4
check "HOOK_SUMMARY has a description from the hook header" grep -qF '`block-generated` (PreToolUse): refuse hand edits to generated or tool-owned files' "${repo}/CLAUDE.md"
for h in .claude/hooks/*.sh; do check "bash -n ${h}" bash -n "${h}"; check "executable ${h}" test -x "${h}"; done

# Hooks: non-matching input exits 0.
nomatch='{"tool_input":{"file_path":"/nonexistent/readme.txt"}}'
for h in lint-ruby syntax-check-shell-ruby block-generated-files; do
  [ "$(run_hook ".claude/hooks/${h}.sh" "${nomatch}")" = 0 ] && ok "${h} exits 0 on non-matching file" || bad "${h} exits 0 on non-matching file"
done
[ "$(run_hook .claude/hooks/docs-drift.sh '{}')" = 0 ] && ok "docs-drift no-op while unfilled" || bad "docs-drift no-op while unfilled"

# syntax-check: bad shell file exits 2, good one exits 0.
printf 'if then fi (\n' >bad.sh; printf 'echo hi\n' >good.sh
[ "$(run_hook .claude/hooks/syntax-check-shell-ruby.sh "{\"tool_input\":{\"file_path\":\"${repo}/bad.sh\"}}")" = 2 ] && ok "syntax-check exits 2 on bad shell" || bad "syntax-check exits 2 on bad shell"
[ "$(run_hook .claude/hooks/syntax-check-shell-ruby.sh "{\"tool_input\":{\"file_path\":\"${repo}/good.sh\"}}")" = 0 ] && ok "syntax-check exits 0 on good shell" || bad "syntax-check exits 0 on good shell"

# block-generated: unfilled is inert; once filled it exits 2 on a match.
sed -i.bak -e 's#{{PROTECTED_GLOB_1}}#docs/*#' .claude/hooks/block-generated-files.sh && rm .claude/hooks/block-generated-files.sh.bak
[ "$(run_hook .claude/hooks/block-generated-files.sh "{\"tool_input\":{\"file_path\":\"${repo}/docs/x.html\"}}")" = 2 ] && ok "block-generated exits 2 on protected path" || bad "block-generated exits 2 on protected path"
[ "$(run_hook .claude/hooks/block-generated-files.sh "{\"tool_input\":{\"file_path\":\"${repo}/lib/x.rb\"}}")" = 0 ] && ok "block-generated exits 0 on other path" || bad "block-generated exits 0 on other path"
# ...and no spelling of a protected path bypasses it: relative, dot-dot, symlinked project dir, symlinked file.
ln -s "${repo}" "${work}/repo-link"; mkdir -p docs lib; ln -s ../docs lib/docs-link; ln -s docs/real.html top-link.html
bg() { [ "$(run_hook .claude/hooks/block-generated-files.sh "{\"tool_input\":{\"file_path\":\"$2\"}}")" = "$3" ] && ok "block-generated $1" || bad "block-generated $1"; }
bg "blocks relative path" "docs/x.html" 2
bg "blocks ./ relative path" "./docs/x.html" 2
bg "blocks dot-dot path" "${repo}/lib/../docs/x.html" 2
bg "blocks path via symlinked project dir" "${work}/repo-link/docs/x.html" 2
bg "blocks file reached through a symlinked dir" "${repo}/lib/docs-link/x.html" 2
bg "blocks symlink pointing at a protected file" "${repo}/top-link.html" 2
bg "allows relative unprotected path" "lib/x.rb" 0
bg "allows unprotected path via symlinked project dir" "${work}/repo-link/lib/x.rb" 0

# docs-drift: filled in, a watched change with a failing command exits 2; stop_hook_active exits 0.
sed -i.bak -e "s#{{WATCHED_FILES_REGEX}}#README\\\\.md#" -e "s#{{DOCS_CHECK_COMMAND}}#echo drift; false#" .claude/hooks/docs-drift.sh && rm .claude/hooks/docs-drift.sh.bak
printf 'changed\n' >>README.md
[ "$(run_hook .claude/hooks/docs-drift.sh '{}')" = 2 ] && ok "docs-drift exits 2 when check fails" || bad "docs-drift exits 2 when check fails"
[ "$(run_hook .claude/hooks/docs-drift.sh '{"stop_hook_active":true}')" = 0 ] && ok "docs-drift loop guard" || bad "docs-drift loop guard"
git checkout -q README.md
# docs-drift: a rename counts (destination matched) and so do paths with spaces (plain porcelain quotes them).
sed -e 's#README\\.md#notes/.*\\.md#' .claude/hooks/docs-drift.sh >.claude/hooks/docs-drift-notes.sh
dd() { [ "$(run_hook .claude/hooks/docs-drift-notes.sh '{}')" = "$2" ] && ok "docs-drift $1" || bad "docs-drift $1"; }
dd "ignores a change outside the watched paths" 0
mkdir notes; printf 'old\n' >old.md; git add old.md && git -c user.name=t -c user.email=t@example.com commit -q -m old
git mv old.md "notes/new file.md"
dd "exits 2 on a rename into a watched path (with a space)" 2
git reset -q --hard "${before}"; rm -rf notes
mkdir notes; printf 'new\n' >"notes/my file.md"
dd "exits 2 on an untracked watched path with a space" 2
rm -rf notes .claude/hooks/docs-drift-notes.sh

# lint-ruby bad probe (only with rubocop installed).
if (cd "${repo}" && rubocop --version) >/dev/null 2>&1; then
  printf 'AllCops:\n  NewCops: disable\n' >.rubocop.yml; printf 'def foo(\n' >bad.rb
  [ "$(run_hook .claude/hooks/lint-ruby.sh "{\"tool_input\":{\"file_path\":\"${repo}/bad.rb\"}}")" = 2 ] && ok "lint-ruby exits 2 on unfixable offense" || bad "lint-ruby exits 2 on unfixable offense"
else
  echo "skip - lint-ruby probe (rubocop missing or not runnable from a plain bash shell, e.g. an unset mise shim)"
fi

# Second run without --force must skip everything and not change files.
sum1="$(cat CLAUDE.md .claude/settings.json | shasum)"
"${ROOT}/bin/bootstrap-repo" "${repo}" --hooks lint-ruby --owner @other >"${work}/run2.out" 2>&1
check "second run exits 0" test $? -eq 0
check "second run skips CLAUDE.md" grep -q '^  CLAUDE.md$' <(sed -n '/^Skipped/,/^Merged/p' "${work}/run2.out")
check "second run leaves files unchanged" test "$(cat CLAUDE.md .claude/settings.json | shasum)" = "${sum1}"
check ".gitignore lines not duplicated" test "$(grep -c '^CLAUDE.local.md$' .gitignore)" = 1
check "--force overwrites" bash -c "'${ROOT}/bin/bootstrap-repo' '${repo}' --owner @other --force >/dev/null && grep -q '@other' .github/CODEOWNERS"

# Each hook option alone, in fresh repos; bad option rejected.
for h in lint-ruby syntax-check block-generated docs-drift; do
  d="${work}/solo-${h}"; mkdir -p "${d}"
  "${ROOT}/bin/bootstrap-repo" "${d}" --hooks "${h}" >/dev/null 2>&1
  check "--hooks ${h}: valid settings with 1 hook" test "$(jq '[.hooks[][].hooks[]] | length' "${d}/.claude/settings.json")" = 1
done
"${ROOT}/bin/bootstrap-repo" "${work}/solo-lint-ruby" --hooks nope >/dev/null 2>&1; check "unknown hook rejected" test $? -ne 0

# Opt-in agents: none by default, installed only when asked, unknown rejected.
d="${work}/agents-none"; mkdir -p "${d}"; "${ROOT}/bin/bootstrap-repo" "${d}" >/dev/null 2>&1
check "no --agents: no agent installed" test ! -e "${d}/.claude/agents"
check "no --hooks: no hooks registered" test "$(jq '[.hooks[]?[]?.hooks[]?] | length' "${d}/.claude/settings.json")" = 0
d="${work}/agents-yes"; mkdir -p "${d}"; "${ROOT}/bin/bootstrap-repo" "${d}" --agents security-reviewer >/dev/null 2>&1
check "--agents security-reviewer installs the agent" test -f "${d}/.claude/agents/security-reviewer.md"
check "agent has project name filled" grep -q 'agents-yes' "${d}/.claude/agents/security-reviewer.md"
"${ROOT}/bin/bootstrap-repo" "${work}/agents-none" --agents nope >/dev/null 2>&1; check "unknown agent rejected" test $? -ne 0
check "unknown agent writes nothing" test ! -e "${work}/agents-none/.claude/agents"

# {{HOOK_SUMMARY}}: reported in the run output once filled, and left in place (and reported) without --hooks.
check "run output no longer lists HOOK_SUMMARY" test -z "$(grep 'HOOK_SUMMARY' "${work}/run1.out")"
check "run output flags unfilled placeholders prominently" grep -q '^UNFILLED PLACEHOLDERS' "${work}/run1.out"
check "run output lists file:line: placeholder" grep -q '^  CLAUDE.md:[0-9]*: {{SETUP_COMMAND}}$' "${work}/run1.out"
check "run output ends with an action line" test "$(tail -n 1 "${work}/run1.out" | cut -c1-14)" = "ACTION NEEDED:"
d="${work}/summary-one"; mkdir -p "${d}"; "${ROOT}/bin/bootstrap-repo" "${d}" --hooks docs-drift,docs-drift >"${work}/summary-one.out" 2>&1
check "HOOK_SUMMARY lists a repeated hook once" test "$(grep -c '^- `docs-drift`' "${d}/CLAUDE.md")" = 1
d="${work}/summary-none"; mkdir -p "${d}"; "${ROOT}/bin/bootstrap-repo" "${d}" >"${work}/summary-none.out" 2>&1
check "no --hooks: HOOK_SUMMARY left in place" grep -q '{{HOOK_SUMMARY}}' "${d}/CLAUDE.md"
check "no --hooks: HOOK_SUMMARY reported" grep -q '^  CLAUDE.md:[0-9]*: {{HOOK_SUMMARY}}$' "${work}/summary-none.out"
check "no --hooks: PURPOSE and CONTRIBUTING_DOC reported" test "$(grep -c -e ': {{PURPOSE}}$' -e ': {{CONTRIBUTING_DOC}}$' "${work}/summary-none.out")" = 2

# --purpose / --contributing-doc: arbitrary text is substituted literally (/, &, \, quotes, $, backticks, newlines, {{...}}).
d="${work}/purpose"; mkdir -p "${d}"
awkward='a/b & c \1 \n "q" $x `y` ~ | #1
second line {{HOOK_SUMMARY}}'
"${ROOT}/bin/bootstrap-repo" "${d}" --purpose "${awkward}." --contributing-doc 'https://example.com/a&b/c.md?x=1\2' >"${work}/purpose.out" 2>&1
check "--purpose run exits 0" test $? -eq 0
check "--purpose: awkward text inserted verbatim (trailing period not doubled)" grep -qxF 'purpose: a/b & c \1 \n "q" $x `y` ~ | #1' "${d}/CLAUDE.md"
check "--purpose: second line kept, nothing re-expanded" grep -qxF 'second line {{HOOK_SUMMARY}}. Read `https://example.com/a&b/c.md?x=1\2` before opening a PR.' "${d}/CLAUDE.md"
check "--purpose / --contributing-doc no longer reported" test -z "$(grep -e ': {{PURPOSE}}' -e ': {{CONTRIBUTING_DOC}}' "${work}/purpose.out")"
sum_p="$(shasum <"${d}/CLAUDE.md")"
"${ROOT}/bin/bootstrap-repo" "${d}" --purpose "other" --contributing-doc "CONTRIBUTING.md" >"${work}/purpose2.out" 2>&1
check "re-run with --purpose exits 0" test $? -eq 0
check "re-run does not clobber filled values" test "$(shasum <"${d}/CLAUDE.md")" = "${sum_p}"
check "re-run explains the flags were not applied" grep -q '^Note: CLAUDE.md already existed' "${work}/purpose2.out"
"${ROOT}/bin/bootstrap-repo" "${d}" --hooks lint-ruby >/dev/null 2>&1
check "re-run with --hooks does not duplicate the summary" test "$(grep -c 'lint-ruby' "${d}/CLAUDE.md")" = 0
"${ROOT}/bin/bootstrap-repo" "${d}" --hooks lint-ruby,docs-drift --purpose 'new purpose' --force >/dev/null 2>&1
check "--force refills from this run's flags" grep -q '^purpose: new purpose\. Read `{{CONTRIBUTING_DOC}}`' "${d}/CLAUDE.md"
check "--force refills HOOK_SUMMARY" test "$(grep -c '^- `' "${d}/CLAUDE.md")" = 2

# Argument handling is unchanged: unknown flags and missing values are rejected (exit 64) and write nothing.
d="${work}/args"; mkdir -p "${d}"
for bad in "--nope" "--purpose" "--contributing-doc" "--hooks"; do
  "${ROOT}/bin/bootstrap-repo" "${d}" ${bad} >"${work}/args.out" 2>&1; rc=$?
  check "argument error exits 64: ${bad}" test "${rc}" -eq 64
done
"${ROOT}/bin/bootstrap-repo" "${d}" --nope >"${work}/args.out" 2>&1
check "unknown option message unchanged" grep -q '^unknown option: --nope$' "${work}/args.out"
check "usage mentions the new options" grep -q -e '--purpose' -e '--contributing-doc' "${work}/args.out"
check "argument errors write nothing" test -z "$(ls -A "${d}")"

# Merge into an existing settings.json.
m="${work}/merge"; mkdir -p "${m}/.claude"
cat >"${m}/.claude/settings.json" <<'JSON'
{
  "model": "opus",
  "env": {"FOO": "bar"},
  "permissions": {"allow": ["Bash(git status)"], "deny": ["Bash(rm *)"]},
  "hooks": {"PostToolUse": [{"matcher": "Bash", "hooks": [{"type": "command", "command": "echo mine"}]}]}
}
JSON
"${ROOT}/bin/bootstrap-repo" "${m}" --hooks syntax-check,docs-drift >"${work}/merge1.out" 2>&1
check "merge run exits 0" test $? -eq 0
S="${m}/.claude/settings.json"
check "merge: still valid JSON" jq empty "${S}"
check "merge: extra keys preserved" jq -e '.model == "opus" and .env.FOO == "bar" and .permissions.deny == ["Bash(rm *)"]' "${S}"
check "merge: existing allow entry preserved" jq -e '.permissions.allow == ["Bash(git status)"]' "${S}"
check "merge: existing hook first, ours appended" jq -e '.hooks.PostToolUse[0].hooks[0].command == "echo mine" and (.hooks.PostToolUse | length) == 2' "${S}"
check "merge: Stop hook added once" jq -e '(.hooks.Stop | length) == 1' "${S}"
check "merge output lists merged hooks" grep -q 'hook syntax-check' <(sed -n '/^Merged/,/^Already/p' "${work}/merge1.out")
cp "${S}" "${work}/merge.before"
"${ROOT}/bin/bootstrap-repo" "${m}" --hooks syntax-check,docs-drift >"${work}/merge2.out" 2>&1
check "second merge run exits 0" test $? -eq 0
check "second merge run is a no-op (bytes identical)" cmp -s "${S}" "${work}/merge.before"
check "second run reports hooks already present" grep -q 'hook docs-drift' <(sed -n '/^Already/,/^Agents/p' "${work}/merge2.out")
check "no stray temp files in .claude" test -z "$(find "${m}/.claude" -mindepth 1 -maxdepth 1 ! -name settings.json ! -name hooks)"

# Invalid existing JSON is refused and left untouched.
b="${work}/badjson"; mkdir -p "${b}/.claude"; printf '{ "model": oops,\n' >"${b}/.claude/settings.json"
cp "${b}/.claude/settings.json" "${work}/bad.before"
"${ROOT}/bin/bootstrap-repo" "${b}" --hooks lint-ruby >"${work}/bad.out" 2>&1; rc=$?
check "invalid JSON: refused (nonzero exit)" test "${rc}" -ne 0
check "invalid JSON: file unchanged" cmp -s "${b}/.claude/settings.json" "${work}/bad.before"
check "invalid JSON: clear message" grep -q 'not valid JSON' "${work}/bad.out"
check "invalid JSON: nothing else written" test ! -e "${b}/CLAUDE.md" -a ! -e "${b}/.claude/hooks"

# --ci installs the CI skeleton (opt-in); --test-command fills {{TEST_COMMAND}} literally.
cy="${work}/ci-yes"; mkdir -p "${cy}"
"${ROOT}/bin/bootstrap-repo" "${cy}" --ci --test-command 'make test && echo "a&b\1"' >"${work}/ci1.out" 2>&1
check "--ci --test-command exits 0" test $? -eq 0
check "--ci creates ci.yml" test -f "${cy}/.github/workflows/ci.yml"
check "--ci creates dependabot.yml" test -f "${cy}/.github/dependabot.yml"
check "--test-command inserted literally" grep -qF 'make test && echo "a&b\1"' "${cy}/.github/workflows/ci.yml"
check "--test-command leaves no {{TEST_COMMAND}}" bash -c "! grep -q '{{TEST_COMMAND}}' '${cy}/.github/workflows/ci.yml'"
check ".gitignore has /.remember/" grep -qxF '/.remember/' "${cy}/.gitignore"
check "ci.yml pins checkout by SHA" grep -qF 'uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1' "${cy}/.github/workflows/ci.yml"
check "ci.yml has contents: read permissions" grep -qE '^  contents: read$' "${cy}/.github/workflows/ci.yml"
check "ci.yml has top-level permissions" grep -q '^permissions:' "${cy}/.github/workflows/ci.yml"
check "ci.yml has a ci-gate job" grep -q '^  ci-gate:' "${cy}/.github/workflows/ci.yml"
check "ci-gate runs if: always()" grep -qF 'if: always()' "${cy}/.github/workflows/ci.yml"
check "dependabot.yml groups github-actions" grep -qF 'github-actions' "${cy}/.github/dependabot.yml"
cn="${work}/ci-no"; mkdir -p "${cn}"
"${ROOT}/bin/bootstrap-repo" "${cn}" --ci >"${work}/ci2.out" 2>&1
check "--ci without --test-command lists {{TEST_COMMAND}} as unfilled" grep -qE '^  .github/workflows/ci.yml:[0-9]+: \{\{TEST_COMMAND\}\}$' "${work}/ci2.out"
"${ROOT}/bin/bootstrap-repo" "${work}/ci-no" --test-command x >/dev/null 2>&1; rc=$?
check "--test-command without --ci exits 64" test "${rc}" -eq 64
cm="${work}/ci-multiline"; mkdir -p "${cm}"
"${ROOT}/bin/bootstrap-repo" "${cm}" --ci --test-command $'make a\nb: c' >"${work}/ci4.out" 2>&1; rc=$?
check "multi-line --test-command exits 64" test "${rc}" -eq 64
check "multi-line --test-command message says single line" grep -q 'single line' "${work}/ci4.out"
check "multi-line --test-command writes nothing" test -z "$(ls -A "${cm}")"
cx="${work}/ci-existing"; mkdir -p "${cx}/.github/workflows"; printf 'name: mine\n' >"${cx}/.github/workflows/ci.yml"
"${ROOT}/bin/bootstrap-repo" "${cx}" --ci --test-command x >"${work}/ci3.out" 2>&1
check "existing ci.yml keeps its bytes" test "$(cat "${cx}/.github/workflows/ci.yml")" = "name: mine"
check "existing ci.yml listed under Skipped" grep -q '\.github/workflows/ci.yml' <(sed -n '/^Skipped/,/^Merged/p' "${work}/ci3.out")
"${ROOT}/bin/bootstrap-repo" "${cx}" --ci --test-command x --force >/dev/null 2>&1
check "--force overwrites existing ci.yml" grep -q '^ci-gate:\|^  ci-gate:' "${cx}/.github/workflows/ci.yml"
check "without --ci no ci.yml is created" test ! -e "${repo}/.github/workflows/ci.yml"
check "without --ci no dependabot.yml is created" test ! -e "${repo}/.github/dependabot.yml"

# The personal Macdown hook is not part of the template.
check "no Macdown file anywhere" test -z "$(find "${ROOT}" -path "${ROOT}/.git" -prune -o -iname '*macdown*' -print)"
check "no hooks/optional dir" test ! -e "${ROOT}/hooks/optional"

# No history change in the target.
check "target HEAD unchanged" test "$(git rev-parse HEAD)" = "${before}"
check "target still has one commit" test "$(git rev-list --count HEAD)" = 1

echo; [ "${fails}" -eq 0 ] && echo "all passed" || echo "${fails} failure(s)"
exit "${fails}"
