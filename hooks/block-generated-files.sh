#!/usr/bin/env bash
# PreToolUse hook: refuse hand edits to generated or tool-owned files.
# Fill in PROTECTED (bash globs relative to the repo root) and HINT; unfilled {{...}} entries are ignored.
set -uo pipefail

PROTECTED=("{{PROTECTED_GLOB_1}}" "{{PROTECTED_GLOB_2}}")   # for example "docs/*" "Gemfile.lock"
HINT="{{REGENERATE_HINT}}"                                  # for example "Change the source and regenerate."

command -v jq >/dev/null 2>&1 || exit 0

file="$(jq -r '.tool_input.file_path // empty')"
rel="${file#"${CLAUDE_PROJECT_DIR:-$PWD}"/}"

for glob in "${PROTECTED[@]}"; do
  case "${glob}" in "{{"*) continue ;; esac
  # shellcheck disable=SC2053
  if [[ "${rel}" == ${glob} ]]; then
    echo "${rel} is generated or tool-owned (matches ${glob}). ${HINT}" >&2
    exit 2
  fi
done
exit 0
