#!/usr/bin/env bash
# Test for bin/configure-repo using a stub gh (tests/fixtures/gh-stub); never touches the network.
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH="${SMOKE_TMPDIR:-${TMPDIR:-/tmp}}"
mkdir -p "${SCRATCH}"
work="$(mktemp -d "${SCRATCH}/configure.XXXXXX")" || exit 1
trap 'rm -rf "${work}"' EXIT
fails=0
ok()   { echo "ok   - $1"; }
bad()  { echo "FAIL - $1"; fails=$((fails + 1)); }
check() { local desc="$1"; shift; if "$@" >/dev/null 2>&1; then ok "${desc}"; else bad "${desc}"; fi; }

export GH="${ROOT}/tests/fixtures/gh-stub"
CFG="${ROOT}/bin/configure-repo"
export XDG_CACHE_HOME="${work}/cache"

# new_case <name> <private:true|false> <delete_branch> <merge> <squash> <rebase> <token_perm> <can_approve>
# Builds a stub dir for repo o/r and sets STUB_DIR.
new_case() {
  STUB_DIR="${work}/$1"; export STUB_DIR
  mkdir -p "${STUB_DIR}"
  jq -n --argjson priv "$2" --argjson dbm "$3" --argjson mc "$4" --argjson sq "$5" --argjson rb "$6" \
    '{private:$priv, delete_branch_on_merge:$dbm, allow_merge_commit:$mc, allow_squash_merge:$sq,
      allow_rebase_merge:$rb, security_and_analysis:null}' >"${STUB_DIR}/repos__o__r.json"
  jq -n --arg p "$7" --argjson a "$8" '{default_workflow_permissions:$p, can_approve_pull_request_reviews:$a}' \
    >"${STUB_DIR}/repos__o__r__actions__permissions__workflow.json"
  jq -n '{enabled:true, allowed_actions:"all", sha_pinning_required:false}' \
    >"${STUB_DIR}/repos__o__r__actions__permissions.json"
}
calls() { cat "${STUB_DIR}/calls.log" 2>/dev/null; }
# Non-vacuous: the stub fixtures must exist, so an empty calls.log means the script ran and made no calls.
no_calls() { [ -f "${STUB_DIR}/repos__o__r.json" ] && [ ! -s "${STUB_DIR}/calls.log" ]; }
# any_body_has <jq-filter>: true if some saved request body satisfies the filter
any_body_has() { local b; for b in "${STUB_DIR}"/body-*.json; do [ -f "$b" ] && jq -e "$1" "$b" >/dev/null 2>&1 && return 0; done; return 1; }
# Non-vacuous: requires at least one saved body, then that none matches.
no_body_mentions() { local n; n="$(ls "${STUB_DIR}"/body-*.json 2>/dev/null | wc -l)"; [ "${n}" -gt 0 ] && ! cat "${STUB_DIR}"/body-*.json | grep -Eq "$1"; }

# Usage errors exit 64.
"${CFG}" >/dev/null 2>&1; [ $? -eq 64 ] && ok "no argument exits 64" || bad "no argument exits 64"
"${CFG}" owner >/dev/null 2>&1; [ $? -eq 64 ] && ok "owner without slash exits 64" || bad "owner without slash exits 64"
"${CFG}" a/b/c >/dev/null 2>&1; [ $? -eq 64 ] && ok "a/b/c exits 64" || bad "a/b/c exits 64"
new_case usage false false true true true read false
"${CFG}" o/r --bogus >/dev/null 2>&1; [ $? -eq 64 ] && ok "unknown flag exits 64" || bad "unknown flag exits 64"

# Dry run: public repo that needs every change; prints them, makes no mutating call.
new_case dry false false true true true write true
"${CFG}" o/r >"${work}/dry.out" 2>&1; rc=$?
[ "${rc}" -eq 0 ] && ok "dry run exits 0" || bad "dry run exits 0"
check "dry run makes no mutating calls" no_calls
check "dry run prints would PATCH repos/o/r" grep -Eq 'would PATCH repos/o/r' "${work}/dry.out"
check "dry run prints would PUT workflow permissions" grep -Eq 'would PUT repos/o/r/actions/permissions/workflow' "${work}/dry.out"
check "dry run mentions delete_branch_on_merge" grep -Eq 'delete_branch_on_merge' "${work}/dry.out"
check "dry run mentions squash and rebase" grep -Eq 'allow_squash_merge.*allow_rebase_merge|squash.*rebase' "${work}/dry.out"
check "dry run mentions secret scanning (public)" grep -Eq 'secret_scanning' "${work}/dry.out"

# --apply on the same public repo.
new_case apply false false true true true write true
"${CFG}" o/r --apply >"${work}/apply.out" 2>&1; rc=$?
[ "${rc}" -eq 0 ] && ok "--apply exits 0" || bad "--apply exits 0"
check "calls PATCH repos/o/r" grep -qx 'PATCH repos/o/r' "${STUB_DIR}/calls.log"
check "calls PUT workflow permissions" grep -qx 'PUT repos/o/r/actions/permissions/workflow' "${STUB_DIR}/calls.log"
check "merge-settings body is correct" any_body_has '.delete_branch_on_merge == true and .allow_merge_commit == true and .allow_squash_merge == false and .allow_rebase_merge == false'
check "workflow body is correct" any_body_has '.default_workflow_permissions == "read" and .can_approve_pull_request_reviews == false'
check "public repo: a PATCH carries secret_scanning" any_body_has '.security_and_analysis.secret_scanning.status == "enabled"'
check "public repo: push protection enabled" any_body_has '.security_and_analysis.secret_scanning_push_protection.status == "enabled"'
check "no sha_pinning call without the flag" no_body_mentions 'sha_pinning_required'
check "no PUT to actions/permissions without the flag" bash -c "test -s '${STUB_DIR}/calls.log' && ! grep -qx 'PUT repos/o/r/actions/permissions' '${STUB_DIR}/calls.log'"
check "backup written before mutation" test -s "${work}/cache/repo-bootstrap/o__r/repo-before.json"

# Private repo: no secret scanning calls.
new_case private true false true true true write true
"${CFG}" o/r --apply >/dev/null 2>&1
check "private repo: calls were made" test -s "${STUB_DIR}/calls.log"
check "private repo: no body mentions secret_scanning" no_body_mentions 'secret_scanning'

# Already-correct repo: idempotent. Public with secret scanning on, and private.
new_case clean-public false true true false false read false
jq '.security_and_analysis = {secret_scanning:{status:"enabled"}, secret_scanning_push_protection:{status:"enabled"}}' \
  "${STUB_DIR}/repos__o__r.json" >"${STUB_DIR}/x" && mv -f "${STUB_DIR}/x" "${STUB_DIR}/repos__o__r.json"
"${CFG}" o/r --apply >/dev/null 2>&1; rc=$?
[ "${rc}" -eq 0 ] && ok "already-correct public --apply exits 0" || bad "already-correct public --apply exits 0"
check "already-correct public --apply: zero mutating calls" no_calls
new_case clean-private true true true false false read false
"${CFG}" o/r --apply >/dev/null 2>&1
check "already-correct private --apply: zero mutating calls" no_calls

# --sha-pinning.
new_case sha true true true false false read false
"${CFG}" o/r --apply --sha-pinning >/dev/null 2>&1
check "--sha-pinning: PUT repos/o/r/actions/permissions" grep -qx 'PUT repos/o/r/actions/permissions' "${STUB_DIR}/calls.log"
check "--sha-pinning: body sets sha_pinning_required true and enabled" any_body_has '.sha_pinning_required == true and .enabled == true'
new_case sha-dry true true true false false read false
"${CFG}" o/r --sha-pinning >/dev/null 2>&1
check "--sha-pinning dry run: no mutating calls" no_calls
new_case sha-done true true true false false read false
jq '.sha_pinning_required = true' "${STUB_DIR}/repos__o__r__actions__permissions.json" >"${STUB_DIR}/x" \
  && mv -f "${STUB_DIR}/x" "${STUB_DIR}/repos__o__r__actions__permissions.json"
"${CFG}" o/r --apply --sha-pinning >/dev/null 2>&1
check "--sha-pinning already on: zero mutating calls" no_calls

# Flags reserved for later tasks parse without error.
new_case later true true true false false read false
"${CFG}" o/r --tags --bypass-pr --backup-dir "${work}/bk" >/dev/null 2>&1; [ $? -eq 0 ] && ok "--tags/--bypass-pr/--backup-dir accepted" || bad "--tags/--bypass-pr/--backup-dir accepted"

echo
[ "${fails}" -eq 0 ] && echo "All configure-repo checks passed." || { echo "${fails} check(s) failed."; exit 1; }
