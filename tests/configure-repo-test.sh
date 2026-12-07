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
      allow_rebase_merge:$rb, security_and_analysis:null, default_branch:"main"}' >"${STUB_DIR}/repos__o__r.json"
  jq -n --arg p "$7" --argjson a "$8" '{default_workflow_permissions:$p, can_approve_pull_request_reviews:$a}' \
    >"${STUB_DIR}/repos__o__r__actions__permissions__workflow.json"
  jq -n '{enabled:true, allowed_actions:"all", sha_pinning_required:false}' \
    >"${STUB_DIR}/repos__o__r__actions__permissions.json"
  # Default rulesets state: one branch ruleset (id 1) that already matches the baseline, ci-gate green.
  set_rulesets "$(matching_ruleset)"
  ci_gate green
}
# matching_ruleset: a branch ruleset that already satisfies the baseline (with ci-gate required).
matching_ruleset() {
  jq -n '{id:1, name:"main", target:"branch", enforcement:"active",
    conditions:{ref_name:{include:["~DEFAULT_BRANCH"], exclude:[]}},
    bypass_actors:[{actor_id:5, actor_type:"RepositoryRole", bypass_mode:"always"}],
    rules:[{type:"deletion"},{type:"non_fast_forward"},
      {type:"pull_request", parameters:{allowed_merge_methods:["merge"], dismiss_stale_reviews_on_push:false,
        require_code_owner_review:true, require_extra_approval_for_unattributed_changes:true,
        require_last_push_approval:false, required_approving_review_count:0,
        required_review_thread_resolution:false, required_reviewers:[]}},
      {type:"required_signatures"},
      {type:"required_status_checks", parameters:{do_not_enforce_on_create:true, strict_required_status_checks_policy:false,
        required_status_checks:[{context:"ci-gate", integration_id:15368}]}}]}'
}
# set_rulesets <json>...: write each ruleset fixture (by its id) and the listing. With no argument, no rulesets.
set_rulesets() {
  local rs
  rm -f "${STUB_DIR}"/repos__o__r__rulesets__*.json
  for rs in "$@"; do printf '%s' "${rs}" >"${STUB_DIR}/repos__o__r__rulesets__$(jq -r .id <<<"${rs}").json"; done
  if [ $# -eq 0 ]; then echo '[]'; else printf '%s\n' "$@" | jq -s '[.[] | {id, name, target, enforcement}]'; fi >"${STUB_DIR}/repos__o__r__rulesets.json"
}
# ci_gate green|red: the check-runs fixture for the default branch head.
ci_gate() {
  jq -n --arg c "$([ "$1" = green ] && echo success || echo failure)" \
    '{check_runs:[{name:"lint", conclusion:"success"}, {name:"ci-gate", conclusion:$c}]}' \
    >"${STUB_DIR}/repos__o__r__commits__main__check-runs?per_page=100.json"
}
call_count() { wc -l <"${STUB_DIR}/calls.log" 2>/dev/null | tr -d ' '; }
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
check "backup written before mutation" bash -c "ls '${work}'/cache/repo-bootstrap/o__r/repo-before-*Z-*.json"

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
# sha_body_is <jq-filter>: the body of the PUT repos/o/r/actions/permissions call satisfies the filter.
sha_body_is() {
  local n; n="$(grep -nx 'PUT repos/o/r/actions/permissions' "${STUB_DIR}/calls.log" | head -1 | cut -d: -f1)"
  [ -n "${n}" ] && jq -e "$1" "${STUB_DIR}/body-${n}.json"
}
# sha_case <name> <current actions/permissions JSON>: apply --sha-pinning against that GET.
sha_case() {
  new_case "$1" true true true false false read false
  printf '%s' "$2" >"${STUB_DIR}/repos__o__r__actions__permissions.json"
  "${CFG}" o/r --apply --sha-pinning >"${work}/$1.out" 2>&1
}
sha_case sha-sel '{"enabled":true,"allowed_actions":"selected","sha_pinning_required":false}'
check "--sha-pinning keeps allowed_actions selected and sets pinning" sha_body_is '.allowed_actions == "selected" and .sha_pinning_required == true and .enabled == true'
check "--sha-pinning body has only the three known keys" sha_body_is '(keys - ["enabled","allowed_actions","sha_pinning_required"]) == []'
check "--sha-pinning log reports the current value" grep -q 'sha_pinning_required: false -> true' "${work}/sha-sel.out"
sha_case sha-off '{"enabled":false,"allowed_actions":"all","sha_pinning_required":false}'
check "--sha-pinning keeps enabled false" sha_body_is '.enabled == false and .sha_pinning_required == true'
sha_case sha-null '{"enabled":true,"allowed_actions":null}'
check "--sha-pinning omits null allowed_actions" sha_body_is 'has("allowed_actions") | not'
check "--sha-pinning sets pinning when the field is missing" sha_body_is '.sha_pinning_required == true'
check "--sha-pinning log reports unset when the field is missing" grep -q 'sha_pinning_required: unset -> true' "${work}/sha-null.out"

# Flags reserved for later tasks parse without error.
new_case later true true true false false read false
"${CFG}" o/r --tags --bypass-pr --backup-dir "${work}/bk" >/dev/null 2>&1; [ $? -eq 0 ] && ok "--tags/--bypass-pr/--backup-dir accepted" || bad "--tags/--bypass-pr/--backup-dir accepted"

# --- Branch ruleset -----------------------------------------------------------------------------
BASE_RULE_TYPES='[.rules[].type] | sort == ["deletion","non_fast_forward","pull_request","required_signatures","required_status_checks"]'

new_case rs-create true true true false false read false
set_rulesets
"${CFG}" o/r --apply >"${work}/rs.out" 2>&1; rc=$?
[ "${rc}" -eq 0 ] && ok "no branch ruleset: --apply exits 0" || bad "no branch ruleset: --apply exits 0"
check "no branch ruleset: POST repos/o/r/rulesets" grep -qx 'POST repos/o/r/rulesets' "${STUB_DIR}/calls.log"
check "create body: baseline rule types" any_body_has "${BASE_RULE_TYPES}"
check "create body: name main, target branch, active, default branch" any_body_has '.name == "main" and .target == "branch" and .enforcement == "active" and .conditions.ref_name.include == ["~DEFAULT_BRANCH"]'
check "create body: merge only, code owner review, 0 approvals" any_body_has '(.rules[] | select(.type == "pull_request") | .parameters) as $p | $p.allowed_merge_methods == ["merge"] and $p.require_code_owner_review == true and $p.required_approving_review_count == 0'
check "create body: ci-gate check with integration 15368, strict off" any_body_has '(.rules[] | select(.type == "required_status_checks") | .parameters) as $p | $p.required_status_checks == [{context:"ci-gate", integration_id:15368}] and $p.strict_required_status_checks_policy == false and $p.do_not_enforce_on_create == true'
check "create body: bypass actor 5 always" any_body_has '.bypass_actors == [{actor_id:5, actor_type:"RepositoryRole", bypass_mode:"always"}]'
check "create: verified" grep -Eq 'ruleset .*verified$' "${work}/rs.out"
n1="$(call_count)"
"${CFG}" o/r --apply >/dev/null 2>&1
[ "$(call_count)" = "${n1}" ] && ok "create: second --apply makes no calls" || bad "create: second --apply makes no calls"

new_case rs-create-bp true true true false false read false
set_rulesets
"${CFG}" o/r --apply --bypass-pr >/dev/null 2>&1
check "--bypass-pr create: POST made" grep -qx 'POST repos/o/r/rulesets' "${STUB_DIR}/calls.log"
check "--bypass-pr create: bypass mode pull_request" any_body_has '.bypass_actors == [{actor_id:5, actor_type:"RepositoryRole", bypass_mode:"pull_request"}]'

new_case rs-create-red true true true false false read false
set_rulesets
ci_gate red
"${CFG}" o/r --apply >"${work}/rs.out" 2>&1
check "ci-gate red create: POST made" grep -qx 'POST repos/o/r/rulesets' "${STUB_DIR}/calls.log"
check "ci-gate red create: body has the other rules" any_body_has '[.rules[].type] | sort == ["deletion","non_fast_forward","pull_request","required_signatures"]'
check "ci-gate red create: body has no required_status_checks" no_body_mentions 'required_status_checks'
check "ci-gate red create: output says SKIP ci-gate" grep -q 'SKIP ci-gate' "${work}/rs.out"

new_case rs-dry true true true false false read false
set_rulesets
"${CFG}" o/r >"${work}/rs.out" 2>&1
check "ruleset dry run: no mutating calls" no_calls
check "ruleset dry run: would POST rulesets" grep -q 'would POST repos/o/r/rulesets' "${work}/rs.out"

# Existing ruleset missing required_signatures, with squash allowed, plus an unknown rule and a second bypass actor.
new_case rs-merge true true true false false read false
orig="$(matching_ruleset | jq -c '
  .rules |= (map(select(.type != "required_signatures" and .type != "required_status_checks"))
             + [{type:"creation"}])
  | (.rules[] | select(.type == "pull_request") | .parameters) |= (.allowed_merge_methods = ["merge","squash"] | .required_approving_review_count = 2 | .require_code_owner_review = false)
  | .bypass_actors += [{actor_id:7, actor_type:"Team", bypass_mode:"pull_request"}]')"
set_rulesets "${orig}"
ci_gate red
"${CFG}" o/r --apply >"${work}/rs.out" 2>&1; rc=$?
[ "${rc}" -eq 0 ] && ok "existing ruleset: --apply exits 0" || bad "existing ruleset: --apply exits 0"
check "existing ruleset: PUT repos/o/r/rulesets/1" grep -qx 'PUT repos/o/r/rulesets/1' "${STUB_DIR}/calls.log"
check "existing ruleset: no POST" bash -c "test -s '${STUB_DIR}/calls.log' && ! grep -q '^POST' '${STUB_DIR}/calls.log'"
check "existing ruleset: PUT adds required_signatures" any_body_has 'any(.rules[]; .type == "required_signatures")'
check "existing ruleset: PUT narrows merge methods" any_body_has '(.rules[] | select(.type == "pull_request") | .parameters.allowed_merge_methods) == ["merge"]'
check "existing ruleset: PUT keeps unknown rule, approvals, code owner setting" any_body_has 'any(.rules[]; .type == "creation") and (.rules[] | select(.type == "pull_request") | .parameters | .required_approving_review_count == 2 and .require_code_owner_review == false)'
check "existing ruleset: PUT keeps bypass actors unchanged" any_body_has '.bypass_actors == [{actor_id:5, actor_type:"RepositoryRole", bypass_mode:"always"},{actor_id:7, actor_type:"Team", bypass_mode:"pull_request"}]'
check "existing ruleset: PUT payload has exactly the documented keys" any_body_has 'keys == ["bypass_actors","conditions","enforcement","name","rules","target"]'
check "existing ruleset: ci-gate red adds no status check" no_body_mentions 'required_status_checks'
check "existing ruleset: backup holds the original" bash -c "test \"\$(jq -cS . '${work}'/cache/repo-bootstrap/o__r/ruleset-1-before-*Z-*.json)\" = \"\$(jq -cS . <<<'${orig}')\""
check "existing ruleset: verified" grep -Eq 'ruleset .*verified$' "${work}/rs.out"
n1="$(call_count)"
"${CFG}" o/r --apply >/dev/null 2>&1
[ "$(call_count)" = "${n1}" ] && ok "existing ruleset: second --apply makes no calls" || bad "existing ruleset: second --apply makes no calls"

# ci-gate green: appended to existing checks, other checks kept.
new_case rs-gate true true true false false read false
set_rulesets "$(matching_ruleset | jq -c '(.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks) = [{context:"lint", integration_id:1}]')"
"${CFG}" o/r --apply >/dev/null 2>&1
check "existing checks: ci-gate appended, lint kept" any_body_has '(.rules[] | select(.type == "required_status_checks") | .parameters.required_status_checks) == [{context:"lint", integration_id:1},{context:"ci-gate", integration_id:15368}]'
new_case rs-gate-none true true true false false read false
set_rulesets "$(matching_ruleset | jq -c '.rules |= map(select(.type != "required_status_checks"))')"
"${CFG}" o/r --apply >/dev/null 2>&1
check "no check rule, ci-gate green: rule added with strict off" any_body_has '(.rules[] | select(.type == "required_status_checks") | .parameters) | .required_status_checks == [{context:"ci-gate", integration_id:15368}] and .strict_required_status_checks_policy == false and .do_not_enforce_on_create == true'
new_case rs-gate-red true true true false false read false
set_rulesets "$(matching_ruleset | jq -c '.rules |= map(select(.type != "required_status_checks"))')"
ci_gate red
"${CFG}" o/r --apply >"${work}/rs.out" 2>&1
check "no check rule, ci-gate red: no calls" no_calls
check "no check rule, ci-gate red: SKIP ci-gate printed" grep -q 'SKIP ci-gate' "${work}/rs.out"

# --bypass-pr on an existing ruleset.
new_case rs-bp true true true false false read false
"${CFG}" o/r --apply --bypass-pr >/dev/null 2>&1
check "--bypass-pr existing: PUT sets every bypass mode to pull_request" any_body_has '.bypass_actors == [{actor_id:5, actor_type:"RepositoryRole", bypass_mode:"pull_request"}]'

# Already matching: no calls.
new_case rs-match true true true false false read false
"${CFG}" o/r --apply >/dev/null 2>&1
check "matching ruleset: --apply makes no calls" no_calls

# Two branch rulesets: skip, mutate nothing in branch rulesets.
new_case rs-two true true true false false read false
set_rulesets "$(matching_ruleset)" "$(matching_ruleset | jq -c '.id = 2 | .name = "other" | .rules |= map(select(.type != "required_signatures"))')"
"${CFG}" o/r --apply >"${work}/rs.out" 2>&1; rc=$?
[ "${rc}" -eq 0 ] && ok "two branch rulesets: exits 0" || bad "two branch rulesets: exits 0"
check "two branch rulesets: SKIP printed" grep -q 'SKIP' "${work}/rs.out"
check "two branch rulesets: no calls" no_calls
"${CFG}" o/r --apply --tags >/dev/null 2>&1
check "two branch rulesets with --tags: only the tag POST" bash -c "test \"\$(cat '${STUB_DIR}/calls.log')\" = 'POST repos/o/r/rulesets'"
check "two branch rulesets with --tags: that body is the tag ruleset" any_body_has '.target == "tag"'

# --- Tag ruleset ---------------------------------------------------------------------------------
new_case tag-create true true true false false read false
"${CFG}" o/r --apply --tags >"${work}/tag.out" 2>&1
check "--tags: POST repos/o/r/rulesets" grep -qx 'POST repos/o/r/rulesets' "${STUB_DIR}/calls.log"
check "--tags: body is the release tags ruleset" any_body_has '.name == "release tags" and .target == "tag" and .enforcement == "active" and .conditions.ref_name.include == ["refs/tags/v*"] and ([.rules[].type] | sort) == ["deletion","non_fast_forward","update"]'
check "--tags: bypass actor 5 always" any_body_has '.target == "tag" and .bypass_actors == [{actor_id:5, actor_type:"RepositoryRole", bypass_mode:"always"}]'
check "--tags: verified" grep -Eq 'ruleset .*verified$' "${work}/tag.out"
n1="$(call_count)"
"${CFG}" o/r --apply --tags >/dev/null 2>&1
[ "$(call_count)" = "${n1}" ] && ok "--tags: second --apply makes no calls" || bad "--tags: second --apply makes no calls"
new_case tag-bp true true true false false read false
"${CFG}" o/r --apply --tags --bypass-pr >/dev/null 2>&1
check "--tags --bypass-pr: tag bypass stays always" any_body_has '.target == "tag" and .bypass_actors[0].bypass_mode == "always"'
new_case tag-dry true true true false false read false
"${CFG}" o/r --tags >"${work}/tag.out" 2>&1
check "--tags dry run: no calls" no_calls
check "--tags dry run: would POST" grep -q 'would POST repos/o/r/rulesets' "${work}/tag.out"
new_case tag-present true true true false false read false
set_rulesets "$(matching_ruleset)" '{"id":2,"name":"release tags","target":"tag","enforcement":"active"}'
check "tag ruleset fixture lists a tag ruleset" jq -e 'any(.[]; .target == "tag")' "${STUB_DIR}/repos__o__r__rulesets.json"
"${CFG}" o/r --apply --tags >/dev/null 2>&1
check "--tags with an existing tag ruleset: no calls" no_calls
new_case tag-off true true true false false read false
check "tag fixture: no tag ruleset present" jq -e 'all(.[]; .target != "tag")' "${STUB_DIR}/repos__o__r__rulesets.json"
"${CFG}" o/r --apply >/dev/null 2>&1
check "no --tags: no calls" no_calls

# --- Review fixes: failed reads, malformed rulesets, covering rulesets, bypass actors ----------------
# A gh wrapper whose rulesets listing starts failing after FAIL_AFTER reads.
cat >"${work}/gh-flaky" <<WRAP
#!/usr/bin/env bash
if [ "\${1:-}" = api ] && [ "\${2:-}" = "repos/o/r/rulesets" ]; then
  n=\$(( \$(cat "\${STUB_DIR}/lists" 2>/dev/null || echo 0) + 1 )); echo "\${n}" >"\${STUB_DIR}/lists"
  if [ "\${n}" -gt "\${FAIL_AFTER}" ]; then echo "gh: HTTP 502" >&2; exit 1; fi
fi
exec "${ROOT}/tests/fixtures/gh-stub" "\$@"
WRAP
chmod +x "${work}/gh-flaky"

new_case list-fail true true true false false read false
rm -f "${STUB_DIR}/repos__o__r__rulesets.json"
"${CFG}" o/r --apply --tags >"${work}/lf.out" 2>&1; rc=$?
[ "${rc}" -ne 0 ] && ok "failed branch listing: exits non-zero" || bad "failed branch listing: exits non-zero"
check "failed branch listing: error printed" grep -q 'cannot read repos/o/r/rulesets' "${work}/lf.out"
check "failed branch listing: zero POST/PUT calls" no_calls

new_case list-fail-tag true true true false false read false
FAIL_AFTER=1 GH="${work}/gh-flaky" "${CFG}" o/r --apply --tags >"${work}/lf.out" 2>&1; rc=$?
[ "${rc}" -ne 0 ] && ok "failed tag listing: exits non-zero" || bad "failed tag listing: exits non-zero"
check "failed tag listing: the listing was read twice" test "$(cat "${STUB_DIR}/lists")" = 2
check "failed tag listing: zero POST/PUT calls" no_calls
new_case list-ok-tag true true true false false read false
FAIL_AFTER=99 GH="${work}/gh-flaky" "${CFG}" o/r --apply --tags >/dev/null 2>&1
check "tag listing healthy (companion): the tag POST happens" grep -qx 'POST repos/o/r/rulesets' "${STUB_DIR}/calls.log"

for variant in "no-bypass-actors:del(.bypass_actors)" "null-rules:.rules = null"; do
  for flag in "" "--bypass-pr"; do
    new_case "mal-${variant%%:*}" true true true false false read false
    set_rulesets "$(matching_ruleset | jq -c "${variant#*:}")"
    jq -e . "${STUB_DIR}/repos__o__r__rulesets__1.json" >/dev/null && ok "${variant%%:*}: fixture exists"
    # shellcheck disable=SC2086
    "${CFG}" o/r --apply ${flag} >"${work}/mal.out" 2>&1; rc=$?
    [ "${rc}" -ne 0 ] && ok "${variant%%:*} ${flag}: exits non-zero" || bad "${variant%%:*} ${flag}: exits non-zero"
    check "${variant%%:*} ${flag}: no PUT or POST (so no empty or null body)" no_calls
  done
done

# A lone branch ruleset that covers only release branches is neither counted nor modified.
new_case rs-release true true true false false read false
set_rulesets "$(matching_ruleset | jq -c '.id = 5 | .name = "release" | .conditions.ref_name.include = ["refs/heads/release/*"] | .rules |= map(select(.type != "required_signatures"))')"
"${CFG}" o/r --apply >"${work}/rel.out" 2>&1
check "release-only ruleset: a new ruleset is POSTed" grep -qx 'POST repos/o/r/rulesets' "${STUB_DIR}/calls.log"
check "release-only ruleset: the new body covers the default branch" any_body_has '.name == "main" and .conditions.ref_name.include == ["~DEFAULT_BRANCH"]'
check "release-only ruleset: no PUT to the release ruleset" bash -c "test -s '${STUB_DIR}/calls.log' && ! grep -q '^PUT' '${STUB_DIR}/calls.log'"
n1="$(call_count)"
"${CFG}" o/r --apply >/dev/null 2>&1
[ "$(call_count)" = "${n1}" ] && ok "release-only ruleset: second --apply makes no calls" || bad "release-only ruleset: second --apply makes no calls"

# Covering means: include only ~DEFAULT_BRANCH / refs/heads/<default>, default branch not excluded.
new_case rs-cover true true true false false read false
set_rulesets "$(matching_ruleset | jq -c '.conditions.ref_name.include = ["refs/heads/main"]')"
"${CFG}" o/r --apply >/dev/null 2>&1; rc=$?
[ "${rc}" -eq 0 ] && ok "include refs/heads/main: exits 0" || bad "include refs/heads/main: exits 0"
check "include refs/heads/main: covering and matching, no calls" no_calls
new_case rs-cover-ex true true true false false read false
set_rulesets "$(matching_ruleset | jq -c '.conditions.ref_name.exclude = ["refs/heads/release/*"]')"
"${CFG}" o/r --apply >/dev/null 2>&1; rc=$?
[ "${rc}" -eq 0 ] && ok "include ~DEFAULT_BRANCH, exclude release/*: exits 0" || bad "include ~DEFAULT_BRANCH, exclude release/*: exits 0"
check "include ~DEFAULT_BRANCH, exclude release/*: still covering, no calls" no_calls

# Broader or excluding rulesets are left alone; a dedicated main ruleset is created next to them.
for cond in '{"include":["~ALL"],"exclude":[]}' '{"include":["~ALL"],"exclude":["~DEFAULT_BRANCH"]}' \
            '{"include":["refs/heads/release/*","~DEFAULT_BRANCH"],"exclude":[]}' '{"include":["refs/heads/*"],"exclude":[]}' \
            '{"include":["~DEFAULT_BRANCH"],"exclude":["refs/heads/main"]}'; do
  new_case rs-broad true true true false false read false
  set_rulesets "$(matching_ruleset | jq -c --argjson c "${cond}" '.name = "base" | .conditions.ref_name = $c | .rules |= map(select(.type != "required_signatures"))')"
  "${CFG}" o/r --apply >"${work}/broad.out" 2>&1
  check "non-covering ${cond}: POST of a dedicated main ruleset" grep -qx 'POST repos/o/r/rulesets' "${STUB_DIR}/calls.log"
  check "non-covering ${cond}: the existing ruleset is named base (so main is only the POSTed one)" jq -e '.name == "base"' "${STUB_DIR}/repos__o__r__rulesets__1.json"
  check "non-covering ${cond}: the created main ruleset is verified by name" grep -q "ruleset 'main' verified" "${work}/broad.out"
  check "non-covering ${cond}: new body targets only the default branch" any_body_has '.name == "main" and .conditions.ref_name.include == ["~DEFAULT_BRANCH"]'
  check "non-covering ${cond}: no PUT to the existing ruleset" bash -c "test -s '${STUB_DIR}/calls.log' && ! grep -q '^PUT' '${STUB_DIR}/calls.log'"
  n1="$(call_count)"
  "${CFG}" o/r --apply >/dev/null 2>&1
  [ "$(call_count)" = "${n1}" ] && ok "non-covering ${cond}: second --apply makes no calls" || bad "non-covering ${cond}: second --apply makes no calls"
done

# Unidentifiable conditions abort without any write.
for variant in 'include-string:.conditions.ref_name.include = "~DEFAULT_BRANCH"' 'exclude-string:.conditions.ref_name.exclude = "x"' \
               'no-conditions:del(.conditions)' 'no-ref-name:del(.conditions.ref_name)'; do
  new_case "rs-bad-${variant%%:*}" true true true false false read false
  set_rulesets "$(matching_ruleset | jq -c "${variant#*:}")"
  "${CFG}" o/r --apply >"${work}/bad.out" 2>&1; rc=$?
  if [ "${rc}" -ne 0 ]; then ok "${variant%%:*}: exits non-zero"; else bad "${variant%%:*}: exits non-zero"; fi
  check "${variant%%:*}: message printed" grep -q 'cannot tell which branches ruleset 1 covers' "${work}/bad.out"
  check "${variant%%:*}: zero mutating calls" no_calls
done
new_case rs-bad-json true true true false false read false
echo 'not json' >"${STUB_DIR}/repos__o__r__rulesets__1.json"
"${CFG}" o/r --apply >"${work}/bad.out" 2>&1; rc=$?
if [ "${rc}" -ne 0 ]; then ok "non-JSON detail: exits non-zero"; else bad "non-JSON detail: exits non-zero"; fi
check "non-JSON detail: message printed" grep -q 'cannot tell which branches ruleset 1 covers' "${work}/bad.out"
check "non-JSON detail: zero mutating calls" no_calls

# Backups: timestamped, never overwritten, nothing written by a dry run.
new_case bk true true true false false read false
set_rulesets "$(matching_ruleset | jq -c '.rules |= map(select(.type != "required_signatures" and .type != "required_status_checks"))')"
ci_gate red
bkdir="${work}/cache/repo-bootstrap/o__r"
rm -rf "${bkdir}"
"${CFG}" o/r >"${work}/bk.out" 2>&1
check "dry run: a change was pending" grep -q 'would PUT repos/o/r/rulesets/1' "${work}/bk.out"
check "dry run: no backup directory" test ! -e "${bkdir}"
"${CFG}" o/r --apply >/dev/null 2>&1
ci_gate green
"${CFG}" o/r --apply >/dev/null 2>&1
check "two applies: two ruleset backups" test "$(ls "${bkdir}"/ruleset-1-before-*Z-*.json | wc -l | tr -d ' ')" = 2
check "two applies: two repo backups" test "$(ls "${bkdir}"/repo-before-*Z-*.json | wc -l | tr -d ' ')" = 2
check "two applies: no unstamped backup names" test ! -e "${bkdir}/repo-before.json" -a ! -e "${bkdir}/ruleset-1-before.json"
check "two applies: exactly one ruleset backup holds the original (no signatures)" bash -c "test \"\$(jq -s '[.[] | select(all(.rules[]; .type != \"required_signatures\"))] | length' '${bkdir}'/ruleset-1-before-*Z-*.json)\" = 1"
check "two applies: the other ruleset backup holds the first run's result" bash -c "test \"\$(jq -s '[.[] | select(any(.rules[]; .type == \"required_signatures\"))] | length' '${bkdir}'/ruleset-1-before-*Z-*.json)\" = 1"

# VERIFY FAILED: wrapper rewrites the fixture after a ruleset PUT.
cat >"${work}/gh-drift" <<WRAP
#!/usr/bin/env bash
"${ROOT}/tests/fixtures/gh-stub" "\$@"; rc=\$?
if [ "\${2:-}" = "-X" ] && [ "\${3:-}" = PUT ] && [[ "\${4:-}" == */rulesets/* ]]; then
  f="\${STUB_DIR}/\${4//\//__}.json"
  jq "\${POST_PUT_JQ}" "\${f}" >"\${f}.tmp" && command mv -f "\${f}.tmp" "\${f}"
fi
exit \${rc}
WRAP
chmod +x "${work}/gh-drift"
for drift in '.conditions.ref_name.include = ["refs/heads/other"]' '.rules |= map(select(.type != "required_signatures"))'; do
  new_case rs-drift true true true false false read false
  set_rulesets "$(matching_ruleset | jq -c '.rules |= map(select(.type != "required_signatures"))')"
  POST_PUT_JQ="${drift}" GH="${work}/gh-drift" "${CFG}" o/r --apply >"${work}/drift.out" 2>"${work}/drift.err"; rc=$?
  check "drift ${drift}: the PUT happened" grep -qx 'PUT repos/o/r/rulesets/1' "${STUB_DIR}/calls.log"
  check "drift ${drift}: VERIFY FAILED printed" grep -q 'VERIFY FAILED' "${work}/drift.out"
  if [ "${rc}" -ne 0 ]; then ok "drift ${drift}: exits non-zero"; else bad "drift ${drift}: exits non-zero"; fi
  check "drift ${drift}: summary on stderr" grep -q 'verification failed' "${work}/drift.err"
done
new_case rs-nodrift true true true false false read false
set_rulesets "$(matching_ruleset | jq -c '.rules |= map(select(.type != "required_signatures"))')"
POST_PUT_JQ='.' GH="${work}/gh-drift" "${CFG}" o/r --apply >"${work}/drift.out" 2>&1; rc=$?
if [ "${rc}" -eq 0 ]; then ok "no drift: exits 0"; else bad "no drift: exits 0"; fi
check "no drift: verified printed" grep -Eq 'ruleset 1 verified$' "${work}/drift.out"

# Disabled covering ruleset: note logged, enforcement left alone.
new_case rs-disabled true true true false false read false
set_rulesets "$(matching_ruleset | jq -c '.enforcement = "disabled" | .rules |= map(select(.type != "required_signatures"))')"
"${CFG}" o/r --apply >"${work}/dis.out" 2>&1
check "disabled ruleset: PUT made" grep -qx 'PUT repos/o/r/rulesets/1' "${STUB_DIR}/calls.log"
check "disabled ruleset: PUT body keeps enforcement disabled" any_body_has '.enforcement == "disabled" and any(.rules[]; .type == "required_signatures")'
check "disabled ruleset: note logged" grep -q 'enforcement is disabled' "${work}/dis.out"

# --bypass-pr changes only "always" actors that are not deploy keys.
new_case rs-actors true true true false false read false
set_rulesets "$(matching_ruleset | jq -c '.bypass_actors = [{actor_id:5, actor_type:"RepositoryRole", bypass_mode:"always"},{actor_id:9, actor_type:"DeployKey", bypass_mode:"always"},{actor_id:7, actor_type:"Team", bypass_mode:"exempt"}]')"
"${CFG}" o/r --apply --bypass-pr >/dev/null 2>&1
check "--bypass-pr actors: PUT made" grep -qx 'PUT repos/o/r/rulesets/1' "${STUB_DIR}/calls.log"
check "--bypass-pr actors: only the always non-deploy-key actor changed" any_body_has '.bypass_actors == [{actor_id:5, actor_type:"RepositoryRole", bypass_mode:"pull_request"},{actor_id:9, actor_type:"DeployKey", bypass_mode:"always"},{actor_id:7, actor_type:"Team", bypass_mode:"exempt"}]'

# Two covering rulesets plus one non-covering: skip.
new_case rs-two-plus true true true false false read false
set_rulesets "$(matching_ruleset)" "$(matching_ruleset | jq -c '.id = 2 | .name = "second" | .conditions.ref_name.include = ["refs/heads/main"] | .rules |= map(select(.type != "required_signatures"))')" "$(matching_ruleset | jq -c '.id = 3 | .name = "release" | .conditions.ref_name.include = ["refs/heads/release/*"]')"
"${CFG}" o/r --apply >"${work}/two.out" 2>&1
check "2 covering + 1 other: SKIP printed" grep -q 'SKIP branch ruleset' "${work}/two.out"
check "2 covering + 1 other: no calls" no_calls

# VERIFY FAILED after a create: the POST happens, but the follow-up listing does not contain the new ruleset.
cat >"${work}/gh-lost" <<WRAP
#!/usr/bin/env bash
"${ROOT}/tests/fixtures/gh-stub" "\$@"; rc=\$?
if [ "\${2:-}" = "-X" ] && [ "\${3:-}" = POST ] && [ "\${4:-}" = "repos/o/r/rulesets" ]; then echo '[]' >"\${STUB_DIR}/repos__o__r__rulesets.json"; fi
exit \${rc}
WRAP
chmod +x "${work}/gh-lost"
new_case create-lost true true true false false read false
set_rulesets
GH="${work}/gh-lost" "${CFG}" o/r --apply >"${work}/lost.out" 2>"${work}/lost.err"; rc=$?
check "create not listed: the POST happened" grep -qx 'POST repos/o/r/rulesets' "${STUB_DIR}/calls.log"
check "create not listed: the POSTed body is the main ruleset" any_body_has '.name == "main" and .target == "branch"'
check "create not listed: VERIFY FAILED names the ruleset" grep -q "VERIFY FAILED: ruleset 'main' not found after create" "${work}/lost.out"
if [ "${rc}" -eq 1 ]; then ok "create not listed: exits 1"; else bad "create not listed: exits 1 (got ${rc})"; fi
check "create not listed: summary on stderr" grep -q 'verification failed' "${work}/lost.err"
# Same, when the listing read itself fails after the POST (the FAIL_AFTER=1 wrapper allows only the first listing).
new_case create-list-fails true true true false false read false
set_rulesets
FAIL_AFTER=1 GH="${work}/gh-flaky" "${CFG}" o/r --apply >"${work}/lost.out" 2>"${work}/lost.err"; rc=$?
check "create then listing fails: the POST happened" grep -qx 'POST repos/o/r/rulesets' "${STUB_DIR}/calls.log"
check "create then listing fails: VERIFY FAILED printed" grep -q "VERIFY FAILED: ruleset 'main' not found after create" "${work}/lost.out"
if [ "${rc}" -eq 1 ]; then ok "create then listing fails: exits 1"; else bad "create then listing fails: exits 1 (got ${rc})"; fi
# Companion: with a healthy listing the same create verifies and exits 0.
new_case create-found true true true false false read false
set_rulesets
"${CFG}" o/r --apply >"${work}/lost.out" 2>&1; rc=$?
if [ "${rc}" -eq 0 ]; then ok "create listed (companion): exits 0"; else bad "create listed (companion): exits 0"; fi
check "create listed (companion): verified printed" grep -q "ruleset 'main' verified" "${work}/lost.out"
# VERIFY FAILED when the updated ruleset cannot be re-read after the PUT.
cat >"${work}/gh-noreread" <<WRAP
#!/usr/bin/env bash
"${ROOT}/tests/fixtures/gh-stub" "\$@"; rc=\$?
if [ "\${2:-}" = "-X" ] && [ "\${3:-}" = PUT ]; then command rm -f "\${STUB_DIR}/\${4//\//__}.json"; fi
exit \${rc}
WRAP
chmod +x "${work}/gh-noreread"
new_case put-noreread true true true false false read false
set_rulesets "$(matching_ruleset | jq -c '.rules |= map(select(.type != "required_signatures"))')"
GH="${work}/gh-noreread" "${CFG}" o/r --apply >"${work}/nr.out" 2>&1; rc=$?
check "PUT then re-read fails: the PUT happened" grep -qx 'PUT repos/o/r/rulesets/1' "${STUB_DIR}/calls.log"
check "PUT then re-read fails: VERIFY FAILED: cannot re-read" grep -q 'VERIFY FAILED: cannot re-read ruleset 1' "${work}/nr.out"
if [ "${rc}" -eq 1 ]; then ok "PUT then re-read fails: exits 1"; else bad "PUT then re-read fails: exits 1 (got ${rc})"; fi

# --skip. gh-reads wraps the stub and logs every read path to reads.log (the stub itself logs only mutating calls).
cat >"${work}/gh-reads" <<WRAP
#!/usr/bin/env bash
if [ "\${1:-}" = api ] && [ "\${2:-}" != "-X" ]; then echo "\${2}" >>"\${STUB_DIR}/reads.log"; fi
exec "${ROOT}/tests/fixtures/gh-stub" "\$@"
WRAP
chmod +x "${work}/gh-reads"
read_count() { grep -cxF "$1" "${STUB_DIR}/reads.log" 2>/dev/null; }
# patch_bodies: every saved body of a PATCH repos/o/r call, one JSON per line.
patch_bodies() {
  local n
  for n in $(grep -nx 'PATCH repos/o/r' "${STUB_DIR}/calls.log" | cut -d: -f1); do jq -c . "${STUB_DIR}/body-${n}.json"; done
}
# Usage errors for --skip.
new_case skip-usage false false true true true read false
# skip_usage <label> <value> [shell]: --skip with that exact value exits 64 and prints the usage text.
skip_usage() {
  local rc
  "${3:-bash}" "${CFG}" o/r --skip "$2" >/dev/null 2>"${work}/su.err"; rc=$?
  if [ "${rc}" -eq 64 ] && grep -q '^usage:' "${work}/su.err"; then ok "$1 exits 64 with usage"; else bad "$1 exits 64 with usage (got ${rc})"; fi
}
skip_usage "unknown step" "bogus"
skip_usage "empty value" ""
skip_usage "known then unknown step" "merge-settings,bogus"
skip_usage "leading comma" ",workflow-token"
skip_usage "doubled comma" "workflow-token,,security"
skip_usage "trailing comma" "merge-settings,"
skip_usage "value with a space" "merge-settings delete-branch"
skip_usage "value with a newline" $'workflow-token\nbogus'
skip_usage "newline-only value" $'\n'
if [ -x /bin/bash ]; then skip_usage "newline-only value (/bin/bash)" $'\n' /bin/bash; fi
"${CFG}" o/r --skip >/dev/null 2>&1; rc=$?
if [ "${rc}" -eq 64 ]; then ok "--skip with no argument exits 64"; else bad "--skip with no argument exits 64 (got ${rc})"; fi
"${CFG}" o/r --skip bogus >/dev/null 2>"${work}/su.err"
check "unknown step error lists the valid names" grep -q 'merge-settings delete-branch workflow-token security sha-pinning branch-ruleset tag-ruleset' "${work}/su.err"
check "usage text lists --skip" grep -q -- '--skip <step>' "${work}/su.err"
check "usage errors made no calls" no_calls

# Comma list and repeated flag both accumulate.
new_case skip-list false false true true true write true
"${CFG}" o/r --apply --skip workflow-token,security --skip merge-settings >"${work}/sk.out" 2>&1; rc=$?
if [ "${rc}" -eq 0 ]; then ok "comma list plus repeated flag exits 0"; else bad "comma list plus repeated flag exits 0 (got ${rc})"; fi
for st in workflow-token security merge-settings; do check "skipped: ${st} printed" grep -qx "   - skipped: ${st}" "${work}/sk.out"; done
check "delete-branch not printed as skipped" bash -c "! grep -q 'skipped: delete-branch' '${work}/sk.out'"
check "list: only the delete-branch PATCH was sent" test "$(call_count)" = 1
check "list: that PATCH carries only delete_branch_on_merge" test "$(patch_bodies)" = '{"delete_branch_on_merge":true}'

# Partial skip of the shared PATCH.
new_case skip-del true false true true true read false
"${CFG}" o/r --apply --skip delete-branch >/dev/null 2>&1; rc=$?
if [ "${rc}" -eq 0 ]; then ok "--skip delete-branch exits 0"; else bad "--skip delete-branch exits 0"; fi
check "delete-branch skipped: PATCH has the merge keys" any_body_has '.allow_merge_commit == true and .allow_squash_merge == false and .allow_rebase_merge == false'
check "delete-branch skipped: PATCH has no delete_branch_on_merge key" any_body_has 'has("allow_squash_merge") and (has("delete_branch_on_merge") | not)'
check "delete-branch skipped: exactly one PATCH" test "$(patch_bodies | wc -l | tr -d ' ')" = 1
new_case skip-merge true false true true true read false
"${CFG}" o/r --apply --skip merge-settings >/dev/null 2>&1
check "merge-settings skipped: PATCH is only delete_branch_on_merge" test "$(patch_bodies)" = '{"delete_branch_on_merge":true}'
new_case skip-both true false true true true write true
"${CFG}" o/r --apply --skip delete-branch,merge-settings >"${work}/sk.out" 2>&1; rc=$?
if [ "${rc}" -eq 0 ]; then ok "both repo steps skipped exits 0"; else bad "both repo steps skipped exits 0"; fi
check "both repo steps skipped: no repo PATCH" bash -c "test -f '${STUB_DIR}/repos__o__r.json' && ! grep -qx 'PATCH repos/o/r' '${STUB_DIR}/calls.log'"
check "both repo steps skipped (companion): workflow PUT still sent" grep -qx 'PUT repos/o/r/actions/permissions/workflow' "${STUB_DIR}/calls.log"
# Idempotence of the partial skip: a repo with delete_branch_on_merge already true and merge keys wrong still gets only the merge keys.
new_case skip-idem true true true true true read false
"${CFG}" o/r --apply --skip delete-branch >/dev/null 2>&1
check "delete-branch skipped, already on: PATCH has merge keys only" any_body_has 'has("allow_squash_merge") and (has("delete_branch_on_merge") | not)'

# workflow-token, security, sha-pinning.
new_case skip-wt false false true false false write true
GH="${work}/gh-reads" "${CFG}" o/r --apply --skip workflow-token >/dev/null 2>&1
check "workflow-token skipped: no workflow PUT" bash -c "test -s '${STUB_DIR}/calls.log' && ! grep -qx 'PUT repos/o/r/actions/permissions/workflow' '${STUB_DIR}/calls.log'"
check "workflow-token skipped: the workflow permissions were not read" test "$(read_count repos/o/r/actions/permissions/workflow)" = 0
check "workflow-token skipped (companion): repo was read" test "$(read_count repos/o/r)" = 1
new_case skip-sec false false true false false read false
"${CFG}" o/r --apply --skip security >/dev/null 2>&1
check "security skipped: calls were made" test -s "${STUB_DIR}/calls.log"
check "security skipped: no body mentions secret_scanning" no_body_mentions 'secret_scanning'
new_case skip-sec-c false false true false false read false
"${CFG}" o/r --apply >/dev/null 2>&1
check "security not skipped (companion): body mentions secret_scanning" any_body_has '.security_and_analysis.secret_scanning.status == "enabled"'
new_case skip-sha true true true false false write true
GH="${work}/gh-reads" "${CFG}" o/r --apply --skip sha-pinning --sha-pinning >"${work}/sk.out" 2>&1; rc=$?
if [ "${rc}" -eq 0 ]; then ok "skip sha-pinning with --sha-pinning exits 0"; else bad "skip sha-pinning with --sha-pinning exits 0"; fi
check "skip wins over --sha-pinning: no actions/permissions PUT" bash -c "test -s '${STUB_DIR}/calls.log' && ! grep -qx 'PUT repos/o/r/actions/permissions' '${STUB_DIR}/calls.log'"
check "skip wins over --sha-pinning: actions/permissions not read" test "$(read_count repos/o/r/actions/permissions)" = 0
check "skip wins: skipped line printed" grep -qx '   - skipped: sha-pinning' "${work}/sk.out"
new_case skip-sha-c true true true false false read false
"${CFG}" o/r --apply --sha-pinning >/dev/null 2>&1
check "--sha-pinning without skip (companion): the PUT is sent" grep -qx 'PUT repos/o/r/actions/permissions' "${STUB_DIR}/calls.log"

# branch-ruleset.
new_case skip-br true false true false false read false
set_rulesets
GH="${work}/gh-reads" "${CFG}" o/r --apply --skip branch-ruleset >"${work}/sk.out" 2>&1; rc=$?
if [ "${rc}" -eq 0 ]; then ok "branch-ruleset skipped exits 0"; else bad "branch-ruleset skipped exits 0"; fi
check "branch-ruleset skipped: skipped line printed" grep -qx '   - skipped: branch-ruleset' "${work}/sk.out"
check "branch-ruleset skipped: no ruleset POST or PUT" bash -c "test -s '${STUB_DIR}/calls.log' && ! grep -q '^[A-Z]* repos/o/r/rulesets' '${STUB_DIR}/calls.log'"
check "branch-ruleset skipped: the rulesets listing was not read" test "$(read_count repos/o/r/rulesets)" = 0
check "branch-ruleset skipped (companion): the repo PATCH still ran" grep -qx 'PATCH repos/o/r' "${STUB_DIR}/calls.log"
new_case skip-br-c true false true false false read false
set_rulesets
"${CFG}" o/r --apply >/dev/null 2>&1
check "branch-ruleset not skipped (companion): ruleset POST happens" grep -qx 'POST repos/o/r/rulesets' "${STUB_DIR}/calls.log"

# tag-ruleset.
new_case skip-tag true true true false false read false
"${CFG}" o/r --apply --skip tag-ruleset --tags >/dev/null 2>&1; rc=$?
if [ "${rc}" -eq 0 ]; then ok "tag-ruleset skipped exits 0"; else bad "tag-ruleset skipped exits 0"; fi
check "tag-ruleset skipped: no tag POST" no_calls
new_case skip-tag-c true true true false false read false
"${CFG}" o/r --apply --tags >/dev/null 2>&1
check "--tags without skip (companion): the tag POST happens" any_body_has '.target == "tag"'

# one-ruleset shape: its one branch ruleset covers main and develop; delete_branch_on_merge stays off.
new_case skip-one-ruleset true false true true false read false
set_rulesets "$(matching_ruleset | jq -c '.conditions.ref_name.include = ["refs/heads/main","refs/heads/develop"]')"
GH="${work}/gh-reads" "${CFG}" o/r --apply --skip delete-branch,branch-ruleset >"${work}/sk.out" 2>&1; rc=$?
if [ "${rc}" -eq 0 ]; then ok "one-ruleset shape exits 0"; else bad "one-ruleset shape exits 0 (got ${rc})"; fi
check "one-ruleset shape: only the merge-settings PATCH was made" test "$(calls)" = 'PATCH repos/o/r'
check "one-ruleset shape: PATCH has no delete_branch_on_merge" any_body_has 'has("allow_squash_merge") and (has("delete_branch_on_merge") | not)'
check "one-ruleset shape: reads are the repo and workflow permissions only" test "$(sort "${STUB_DIR}/reads.log" | tr '\n' ' ')" = 'repos/o/r repos/o/r/actions/permissions/workflow '
check "one-ruleset shape: both skipped lines printed" bash -c "grep -qx '   - skipped: delete-branch' '${work}/sk.out' && grep -qx '   - skipped: branch-ruleset' '${work}/sk.out'"
new_case skip-one-ruleset-c true false true true false read false
set_rulesets "$(matching_ruleset | jq -c '.conditions.ref_name.include = ["refs/heads/main","refs/heads/develop"]')"
"${CFG}" o/r --apply >/dev/null 2>&1
check "one-ruleset shape without --skip (companion): delete_branch_on_merge and a ruleset POST happen" bash -c "grep -qx 'POST repos/o/r/rulesets' '${STUB_DIR}/calls.log' && jq -e '.delete_branch_on_merge == true' '${STUB_DIR}'/body-1.json"

# Dry run with --skip.
new_case skip-dry false false true true true write true
"${CFG}" o/r --skip delete-branch,workflow-token >"${work}/sk.out" 2>&1; rc=$?
if [ "${rc}" -eq 0 ]; then ok "dry run with --skip exits 0"; else bad "dry run with --skip exits 0"; fi
check "dry run with --skip: no mutating calls" no_calls
for st in delete-branch workflow-token; do check "dry run: skipped: ${st} printed" grep -qx "   - skipped: ${st}" "${work}/sk.out"; done
check "dry run (companion): would PATCH printed" grep -q 'would PATCH repos/o/r' "${work}/sk.out"
check "dry run: no workflow PUT planned" bash -c "! grep -q 'would PUT repos/o/r/actions/permissions/workflow' '${work}/sk.out'"
check "dry run: delete_branch_on_merge not in the plan" bash -c "! grep -q 'delete_branch_on_merge' '${work}/sk.out'"

# A skipped step's unreadable data does not fail the run.
new_case skip-unread false false true true true read false
rm -f "${STUB_DIR}/repos__o__r__actions__permissions__workflow.json" "${STUB_DIR}/repos__o__r__rulesets.json"
"${CFG}" o/r --apply --skip workflow-token,branch-ruleset >/dev/null 2>&1; rc=$?
if [ "${rc}" -eq 0 ]; then ok "unreadable skipped data: exits 0"; else bad "unreadable skipped data: exits 0 (got ${rc})"; fi
new_case skip-unread-c false false true true true read false
rm -f "${STUB_DIR}/repos__o__r__actions__permissions__workflow.json"
"${CFG}" o/r --apply >/dev/null 2>&1; rc=$?
if [ "${rc}" -ne 0 ]; then ok "unreadable data without skip (companion): exits non-zero"; else bad "unreadable data without skip (companion): exits non-zero"; fi

echo
[ "${fails}" -eq 0 ] && echo "All configure-repo checks passed." || { echo "${fails} check(s) failed."; exit 1; }
