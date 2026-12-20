#!/usr/bin/env zsh
# Tests for `sec` (../../secretspec/sec.zsh) against a throwaway OpenBao dev server.
# Run: zsh zsh/tests/sec.test.zsh
#
# Fake `security` (the Keychain), `pbcopy`/`pbpaste` (the clipboard) and `secretspec` sit first on PATH, so no real
# login, clipboard or cache is touched. Needs `bao` (brew install openbao); without it the suite fails loudly.

set -u
script_dir="${0:A:h}"
repo_dir="${script_dir:h:h}"
failures=0
pass() { print -r -- "ok   - $1" }
fail() { print -r -- "FAIL - $1"; print -r -- "       $2"; (( failures++ )) }

whence -p bao >/dev/null || { print -r -- "FAIL - bao is not installed (brew install openbao)"; exit 1; }

tmp_dir="$(mktemp -d)"
port=$(( 20000 + RANDOM % 20000 ))
addr="http://127.0.0.1:$port"
bao server -dev -dev-root-token-id=root -dev-listen-address=127.0.0.1:$port >/dev/null 2>&1 &
server_pid=$!
trap 'kill $server_pid 2>/dev/null; rm -rf "$tmp_dir"' EXIT
for i in {1..100}; do curl -s -o /dev/null "$addr/v1/sys/health" && break; sleep 0.05; done

root() { curl -sS -H 'X-Vault-Token: root' "$@"; }
root -X POST --data '{"type":"kv","options":{"version":"2"}}' "$addr/v1/sys/mounts/kv" >/dev/null
root -X POST --data '{"type":"approle"}' "$addr/v1/sys/auth/approle" >/dev/null
root -X POST --data '{"type":"userpass"}' "$addr/v1/sys/auth/userpass" >/dev/null
root -X PUT --data "$(jq -n '{policy: "path \"kv/data/dannel/*\" { capabilities = [\"create\",\"read\",\"patch\",\"list\"] }\npath \"kv/metadata/dannel/*\" { capabilities = [\"read\",\"list\"] }\npath \"kv/metadata/dannel\" { capabilities = [\"list\"] }\npath \"kv/metadata/dannel/\" { capabilities = [\"list\"] }\npath \"kv/data/shared/*\" { capabilities = [\"create\",\"read\",\"patch\",\"list\"] }\npath \"kv/metadata/shared/*\" { capabilities = [\"read\",\"list\"] }"}')" "$addr/v1/sys/policies/acl/dannel-write" >/dev/null
root -X PUT --data "$(jq -n --arg policy 'path "auth/token/create-orphan" {
  capabilities = ["update"]
  allowed_parameters = {
    "policies" = [["dannel-write", "default"]]
    "ttl" = ["300s"]
  }
}' '{policy: $policy}')" "$addr/v1/sys/policies/acl/dannel-mint" >/dev/null
root -X POST --data '{"token_policies":["dannel-write"]}' "$addr/v1/auth/approle/role/dannel" >/dev/null
root -X POST --data '{"password":"fx-pass","token_policies":["dannel-write","dannel-mint"],"token_ttl":28800,"token_max_ttl":28800}' "$addr/v1/auth/userpass/users/dannel" >/dev/null
role_id=$(root "$addr/v1/auth/approle/role/dannel/role-id" | jq -r .data.role_id)
secret_id=$(root -X POST "$addr/v1/auth/approle/role/dannel/secret-id" | jq -r .data.secret_id)

mkdir -p "$tmp_dir/bin"
clip="$tmp_dir/clipboard"; calls="$tmp_dir/secretspec-calls"
print -r -- "#!/usr/bin/env zsh
case \"\$*\" in *role_id*) print -r -- '$role_id';; *secret_id*) print -r -- '$secret_id';; *) exit 44;; esac" > "$tmp_dir/bin/security"
print -r -- "#!/usr/bin/env zsh
cat > '$clip'" > "$tmp_dir/bin/pbcopy"
print -r -- "#!/usr/bin/env zsh
cat '$clip' 2>/dev/null" > "$tmp_dir/bin/pbpaste"
print -r -- "#!/usr/bin/env zsh
print -r -- \"\$*\" >> '$calls'" > "$tmp_dir/bin/secretspec"
chmod +x "$tmp_dir/bin/"*
PATH="$tmp_dir/bin:$PATH"
export SEC_BAO_ADDR="$addr"
export SEC_ACCOUNT=dannel
export SEC_TOKEN_DIR="$tmp_dir/token-cache"
export SEC_TEST_PASSWORD=fx-pass
cache="$SEC_TOKEN_DIR/sec-write-dannel.json"

source "$repo_dir/secretspec/sec.zsh"

# A full path, mount first (kv/dannel/github), read with the root token, not through sec.
stored() { root "$addr/v1/kv/data/${1#kv/}" | jq -r --arg f "$2" '.data.data[$f] // "<missing>"'; }
# Written with the root token, so the read tests below check the path sec reads, not the path sec set wrote.
root -X POST --data '{"data":{"TOKEN":"fx-seeded","OTHER":"fx-seeded-2"}}' "$addr/v1/kv/data/dannel/seeded" >/dev/null
tokens() { root -X LIST "$addr/v1/auth/token/accessors" | jq '.data.keys | length'; }

print -rn -- "fx-value-1" | sec set kv/dannel/github GITHUB_PERSONAL_ACCESS_TOKEN >/dev/null 2>&1
[[ "$(stored kv/dannel/github GITHUB_PERSONAL_ACCESS_TOKEN)" == fx-value-1 ]] && pass "sec set stores a piped value in the field" \
  || fail "sec set stores a piped value in the field" "stored: $(stored kv/dannel/github GITHUB_PERSONAL_ACCESS_TOKEN)"

print -r -- "fx-other" | sec set kv/dannel/github GITHUB_MCP_TOKEN >/dev/null 2>&1
[[ "$(stored kv/dannel/github GITHUB_PERSONAL_ACCESS_TOKEN)" == fx-value-1 ]] && pass "sec set keeps the item's other fields" \
  || fail "sec set keeps the item's other fields" "first field now: $(stored kv/dannel/github GITHUB_PERSONAL_ACCESS_TOKEN)"

[[ "$(stored kv/dannel/github GITHUB_MCP_TOKEN)" == fx-other ]] && pass "sec set drops the trailing newline a pipe adds" \
  || fail "sec set drops the trailing newline a pipe adds" "stored: ${(qqq)$(stored kv/dannel/github GITHUB_MCP_TOKEN)}"

rg -q -- 'cache clear' "$calls" 2>/dev/null && pass "sec set clears SecretSpec's cache" \
  || fail "sec set clears SecretSpec's cache" "secretspec calls: $(cat "$calls" 2>/dev/null)"

out="$(sec set kv/dannel/github GITHUB_MCP_TOKEN 2>&1 <<< "fx-secret-out")"
[[ $out != *fx-secret-out* ]] && pass "sec set prints no value" || fail "sec set prints no value" "output contained the value"
[[ $out != *fx-pass* ]] && pass "sec set prints no password" || fail "sec set prints no password" "output contained the password"

[[ -s $cache ]] && pass "sec set caches the write token" || fail "sec set caches the write token" "cache missing: $cache"
child_tok=$(jq -r .token "$cache")
child_caps=$(curl -sS -H @<(printf 'X-Vault-Token: %s\n' "$child_tok") -X POST --data '{"paths":["auth/token/create","auth/token/create-orphan","kv/data/dannel/x"]}' "$addr/v1/sys/capabilities-self" | jq -c .data)
[[ $child_caps == *'"auth/token/create":["deny"]'* && $child_caps == *'"auth/token/create-orphan":["deny"]'* && $child_caps == *'"kv/data/dannel/x":["create","list","patch","read"]'* ]] && pass "the cached write token is a short token that cannot mint more tokens" || fail "the cached write token is a short token that cannot mint more tokens" "capabilities: $child_caps"
child_ttl=$(curl -sS -H @<(printf 'X-Vault-Token: %s\n' "$child_tok") "$addr/v1/auth/token/lookup-self" | jq -r '.data.ttl')
[[ $child_ttl -le 300 && $child_ttl -ge 290 ]] && pass "the cached write token has a 300-second TTL" || fail "the cached write token has a 300-second TTL" "ttl: $child_ttl"
unset SEC_TEST_PASSWORD
print -rn -- "fx-cached" | sec set kv/dannel/github GITHUB_CACHED_TOKEN >/dev/null 2>&1
[[ "$(stored kv/dannel/github GITHUB_CACHED_TOKEN)" == fx-cached ]] && pass "sec set reuses a valid cached write token without prompting" \
  || fail "sec set reuses a valid cached write token without prompting" "stored: $(stored kv/dannel/github GITHUB_CACHED_TOKEN)"

export SEC_TEST_PASSWORD=fx-pass
jq --argjson past 0 '.expires_at = 0' "$cache" > "$cache.tmp" && mv "$cache.tmp" "$cache"
unset SEC_TEST_PASSWORD
err=$(print -rn -- "x" | sec set kv/dannel/github GITHUB_EXPIRED_TOKEN 2>&1 >/dev/null)
[[ $err == *"OpenBao password"* && $err == *"dannel"* ]] && pass "the password prompt names the account" \
  || fail "the password prompt names the account" "stderr: $err"
print -rn -- "fx-expired" | sec set kv/dannel/github GITHUB_EXPIRED_TOKEN >/dev/null 2>&1; code=$?
(( code != 0 )) && pass "sec set requires the password after the cached token expires" \
  || fail "sec set requires the password after the cached token expires" "exit $code"

export SEC_TEST_PASSWORD=fx-pass
print -rn -- "fx-fresh" | sec set kv/dannel/github GITHUB_FRESH_TOKEN >/dev/null 2>&1
[[ "$(stored kv/dannel/github GITHUB_FRESH_TOKEN)" == fx-fresh ]] && pass "sec set logs in again after the cached token expires" \
  || fail "sec set logs in again after the cached token expires" "stored: $(stored kv/dannel/github GITHUB_FRESH_TOKEN)"

jq '.token = "invalid-token" | .expires_at = 9999999999' "$cache" > "$cache.tmp" && mv "$cache.tmp" "$cache"
print -rn -- "fx-recovered" | sec set kv/dannel/github GITHUB_RECOVERED_TOKEN >/dev/null 2>&1
[[ "$(stored kv/dannel/github GITHUB_RECOVERED_TOKEN)" == fx-recovered ]] && pass "sec set logs in again when a cached token is refused" \
  || fail "sec set logs in again when a cached token is refused" "stored: $(stored kv/dannel/github GITHUB_RECOVERED_TOKEN)"

print -rn -- "fx-logout" | sec set kv/dannel/github GITHUB_LOGOUT_TOKEN >/dev/null 2>&1
before=$(tokens); sec logout >/dev/null 2>&1; after=$(tokens)
[[ ! -e $cache ]] && pass "sec logout removes the cached write token" || fail "sec logout removes the cached write token" "cache still exists"
(( after < before )) && pass "sec logout revokes the cached write token" || fail "sec logout revokes the cached write token" "tokens before $before, after $after"

[[ "$(sec get kv/dannel/seeded TOKEN | cat)" == fx-seeded ]] && pass "sec get writes the value to a pipe" \
  || fail "sec get writes the value to a pipe" "pipe received something else"

rm -f "$clip"; out="$(sec get -c kv/dannel/seeded TOKEN 2>&1)"
[[ "$(cat "$clip" 2>/dev/null)" == fx-seeded ]] && pass "sec get -c puts the value on the clipboard" \
  || fail "sec get -c puts the value on the clipboard" "clipboard: $(cat "$clip" 2>/dev/null)"
[[ $out != *fx-seeded* ]] && pass "sec get -c prints no value" || fail "sec get -c prints no value" "output contained the value"

rm -f "$clip"; SEC_CLIP_SECONDS=1 sec get -c kv/dannel/seeded TOKEN >/dev/null 2>&1; sleep 2
[[ -z "$(cat "$clip" 2>/dev/null)" ]] && pass "the clipboard is cleared after SEC_CLIP_SECONDS" \
  || fail "the clipboard is cleared after SEC_CLIP_SECONDS" "clipboard still holds a value"

[[ "$(sec ls kv/dannel 2>/dev/null)" == *seeded* ]] && pass "sec ls lists item names" || fail "sec ls lists item names" "got: $(sec ls kv/dannel 2>&1)"

f="$(sec fields kv/dannel/seeded 2>/dev/null | sort | paste -sd' ' -)"
[[ $f == "OTHER TOKEN" ]] && pass "sec fields lists field names, not values" \
  || fail "sec fields lists field names, not values" "got: $f"

before=$(tokens); sec get kv/dannel/seeded TOKEN >/dev/null 2>&1; after=$(tokens)
(( after == before )) && pass "sec leaves no login token behind" || fail "sec leaves no login token behind" "tokens before $before, after $after"

# The path is the whole OpenBao path, mount first: nothing is put in front of it.
print -rn -- "fx-no-mount" | sec set neon/app DATABASE_URL >/dev/null 2>&1; code=$?
(( code != 0 )) && pass "sec set fails on a path that does not start with its mount" \
  || fail "sec set fails on a path that does not start with its mount" "exit $code; kv/dannel/neon/app holds: $(stored kv/dannel/neon/app DATABASE_URL)"

print -rn -- "fx-shared" | sec set kv/shared/team API_KEY >/dev/null 2>&1
[[ "$(stored kv/shared/team API_KEY)" == fx-shared ]] && pass "sec set reaches a path outside kv/dannel that the login may write" \
  || fail "sec set reaches a path outside kv/dannel that the login may write" "kv/shared/team holds: $(stored kv/shared/team API_KEY)"

sec get neon/app DATABASE_URL >/dev/null 2>&1; code=$?
(( code != 0 )) && pass "sec get fails on a path it cannot read" || fail "sec get fails on a path it cannot read" "exit $code"

err="$(sec get neon/app DATABASE_URL 2>&1 >/dev/null)"
[[ $err == *neon/app* ]] && pass "sec get names the path it could not read" || fail "sec get names the path it could not read" "stderr: $err"

sec fields neon/app >/dev/null 2>&1; code=$?
(( code != 0 )) && pass "sec fields fails on a path it cannot read" || fail "sec fields fails on a path it cannot read" "exit $code"

sec ls neon >/dev/null 2>&1; code=$?
(( code != 0 )) && pass "sec ls fails on a path it cannot list" || fail "sec ls fails on a path it cannot list" "exit $code"

sec ls >/dev/null 2>&1; code=$?
(( code == 2 )) && pass "sec ls with no path prints its usage and exits 2" || fail "sec ls with no path prints its usage and exits 2" "exit $code"

(( failures == 0 )) && print -r -- "all assertions passed" || { print -r -- "$failures assertion(s) failed"; exit 1; }
