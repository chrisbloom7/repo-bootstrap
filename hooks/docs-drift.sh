#!/usr/bin/env bash
# Stop hook: run the docs consistency command when watched files have uncommitted changes.
# That way docs/code drift is fixed in the same turn. Fill in WATCH_REGEX and DOCS_CMD; unfilled {{...}} = no-op.
set -uo pipefail

WATCH_REGEX='{{WATCHED_FILES_REGEX}}'   # extended regex on repo-relative paths, e.g. 'src/.*\.py|README\.md'
DOCS_CMD='{{DOCS_CHECK_COMMAND}}'       # exits non-zero when docs and code disagree

command -v jq >/dev/null 2>&1 || exit 0
case "${WATCH_REGEX}${DOCS_CMD}" in *"{{"*) exit 0 ;; esac

# A prior Stop-hook block already re-prompted Claude; don't loop.
if [ "$(printf '%s' "$(cat)" | jq -r '.stop_hook_active // false')" = "true" ]; then
  exit 0
fi

cd "${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel)}" || exit 0
# -z gives raw (unquoted) paths, so names with spaces match; a rename or copy entry is "XY new\0old\0",
# and the destination (new) is the path that is matched. -uall lists files inside new untracked directories.
changed=0
while IFS= read -r -d '' entry; do
  status="${entry:0:2}"
  path="${entry:3}"
  case "${status}" in *R* | *C*) IFS= read -r -d '' _old ;; esac
  if printf '%s\n' "${path}" | grep -Eq "^(${WATCH_REGEX})$"; then changed=1; break; fi
done < <(git status --porcelain -z --untracked-files=all)
[ "${changed}" -eq 1 ] || exit 0

if out="$(bash -c "${DOCS_CMD}" 2>&1)"; then
  exit 0
fi
{ echo "Docs check failed (${DOCS_CMD}): docs and code disagree. Update the docs it names."; echo "${out}" | tail -n 40; } >&2
exit 2
