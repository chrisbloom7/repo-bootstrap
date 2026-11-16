#!/usr/bin/env bash
# PreToolUse hook: refuse hand edits to generated or tool-owned files.
# Fill in PROTECTED (bash globs relative to the repo root) and HINT; unfilled {{...}} entries are ignored.
set -uo pipefail

PROTECTED=("{{PROTECTED_GLOB_1}}" "{{PROTECTED_GLOB_2}}")   # for example "docs/*" "Gemfile.lock"
HINT="{{REGENERATE_HINT}}"                                  # for example "Change the source and regenerate."

command -v jq >/dev/null 2>&1 || exit 0

# Resolve a path lexically and through symlinks (the file need not exist yet): relative paths are taken from
# the project directory, and "." / ".." / symlinked components are collapsed, so no spelling bypasses the globs.
resolve() {   # resolve <path> [depth] -> absolute physical path
  local in="$1" depth="${2:-0}" cur="/" comp target
  [ "${depth}" -lt 20 ] || { printf '%s' "${in}"; return; }
  case "${in}" in /*) ;; *) in="${base}/${in}" ;; esac
  local IFS=/ parts
  read -r -a parts <<<"${in}"
  for comp in ${parts[@]+"${parts[@]}"}; do
    case "${comp}" in
      "" | .) ;;
      ..) cur="$(dirname "${cur}")" ;;
      *)
        if [ -L "${cur%/}/${comp}" ]; then
          target="$(readlink "${cur%/}/${comp}")"
          case "${target}" in /*) ;; *) target="${cur%/}/${target}" ;; esac
          cur="$(resolve "${target}" $((depth + 1)))"
        else
          cur="${cur%/}/${comp}"
        fi ;;
    esac
  done
  printf '%s' "${cur}"
}

file="$(jq -r '.tool_input.file_path // empty')"
[ -n "${file}" ] || exit 0
base="$(cd -P "${CLAUDE_PROJECT_DIR:-$PWD}" 2>/dev/null && pwd)" || exit 0
abs="$(resolve "${file}")"
rel="${abs#"${base}"/}"

for glob in "${PROTECTED[@]}"; do
  case "${glob}" in "{{"*) continue ;; esac
  # shellcheck disable=SC2053
  if [[ "${rel}" == ${glob} ]]; then
    echo "${rel} is generated or tool-owned (matches ${glob}). ${HINT}" >&2
    exit 2
  fi
done
exit 0
