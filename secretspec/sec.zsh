# sec: get and set keys in OpenBao from the command line, at any path the login may use. Sourced by
# zsh/custom/150-secretspec. PATH is always the whole OpenBao path, mount first: nothing is put in front of it.
#
#   sec ls PATH             item names under PATH (sec ls kv/dannel/neon)
#   sec fields PATH         field names in the item at PATH (never values)
#   sec get PATH FIELD      at a terminal: to the clipboard, cleared after SEC_CLIP_SECONDS (45); in a pipe: to stdout
#   sec get -c PATH FIELD   always to the clipboard
#   sec set PATH FIELD      value from a pipe (`pbpaste | sec set kv/dannel/github/ssh public_key`) or a hidden
#                           prompt; keeps the item's other fields; then clears SecretSpec's cache so the next read
#                           gets the new value
#   sec logout              revoke the cached write token and remove the cache
#
# Reads log in with the AppRole login in the keyring (service strflt-openbao-dannel, accounts role_id and secret_id)
# and revoke the token after. Writes log in through userpass as the account named by SEC_ACCOUNT or by
# ~/.config/strflt/openbao-account (for example dannel or tsi), asking for that account's OpenBao password at a hidden
# prompt. The write token is cached in a mode-600 file under SEC_TOKEN_DIR, $XDG_RUNTIME_DIR or ~/.cache/strflt until
# its expiry (5 minutes on the live users), so several writes reuse it; `sec logout` clears it early.
# No value goes on a command line, into history or onto the screen.
# Deleting a field, old versions and rollback: OpenBao's web interface, or `bao kv rollback -mount=kv …`.
SEC_BAO_ADDR="${SEC_BAO_ADDR:-https://scrts.strflt.com}"
SEC_KEYRING_SERVICE="${SEC_KEYRING_SERVICE:-strflt-openbao-dannel}"
_SEC_MANIFEST="${${(%):-%x}:A:h}/secretspec.toml"

_sec_keyring() {  # ACCOUNT -> the value, for a pipe
  if (( $+commands[security] )); then security find-generic-password -s "$SEC_KEYRING_SERVICE" -a "$1" -w 2>/dev/null
  # SecretSpec (keyring-rs) stores the account as `username`; `account` is for entries made with secret-tool by hand.
  else secret-tool lookup service "$SEC_KEYRING_SERVICE" username "$1" 2>/dev/null \
    || secret-tool lookup service "$SEC_KEYRING_SERVICE" account "$1" 2>/dev/null; fi
}
_sec_copy()  { if (( $+commands[pbcopy] )); then pbcopy; elif (( $+commands[wl-copy] )); then wl-copy; else xclip -selection clipboard; fi }
_sec_paste() { if (( $+commands[pbpaste] )); then pbpaste; elif (( $+commands[wl-paste] )); then wl-paste -n; else xclip -selection clipboard -o; fi }

_sec_account() {
  local a=${SEC_ACCOUNT:-}
  if [[ -z $a ]]; then
    local f="${XDG_CONFIG_HOME:-$HOME/.config}/strflt/openbao-account"
    [[ -r $f ]] && a=$(<"$f")
  fi
  print -r -- "${a//[[:space:]]/}"
}

_sec_token_dir() {
  local d=${SEC_TOKEN_DIR:-${XDG_RUNTIME_DIR:-$HOME/.cache/strflt}}
  [[ -d $d ]] || mkdir -p -m 700 "$d" 2>/dev/null || return 1
  print -r -- "$d"
}

_sec_cache_valid() {
  local cache=$1 now exp
  [[ -s $cache ]] || return 1
  exp=$(jq -r '.expires_at // 0' "$cache" 2>/dev/null) || return 1
  now=$(date +%s)
  [[ $exp == <-> && $exp -gt $now ]]
}

_sec_login() {  # A ACCOUNT CACHE
  local A=$1 account=$2 cache=$3 pw resp child now ok=0 policy="${account}-write"
  if [[ -n ${SEC_TEST_PASSWORD:-} ]]; then
    pw=$SEC_TEST_PASSWORD
  elif [[ -r /dev/tty ]]; then
    print -nu2 "OpenBao password for $account (write): "
    IFS= read -rs pw </dev/tty || { print -u2; unset pw; return 1; }
    print -u2
  else
    print -u2 "sec: no terminal for the OpenBao password prompt for $account; run this in a terminal"
    return 1
  fi
  resp=$(mktemp "${cache:h}/.sec-login.XXXXXX") || { unset pw; return 1; }
  child=$(mktemp "${cache:h}/.sec-child.XXXXXX") || { unset pw; rm -f "$resp"; return 1; }
  jq -n --rawfile p <(print -rn -- "$pw") '{password: $p}' \
    | curl -sS -X POST --data @- "$A/auth/userpass/login/$account" > "$resp" || ok=$?
  unset pw
  if (( ok != 0 )) || ! jq -e '.auth.client_token' "$resp" >/dev/null 2>&1; then
    print -u2 "sec: OpenBao login as $account failed: $(jq -c '.errors // .' "$resp" 2>/dev/null)"
    rm -f "$resp" "$child" "$cache"
    return 1
  fi
  # Mint the short-lived CLI token, then revoke the long-lived userpass login token.
  jq -nc --arg p "$policy" '{ttl:"300s", policies:[$p,"default"]}' \
    | curl -sS -H @<(jq -r '"X-Vault-Token: " + .auth.client_token' "$resp") \
        -X POST --data @- "$A/auth/token/create-orphan" > "$child" || true
  curl -sS -H @<(jq -r '"X-Vault-Token: " + .auth.client_token' "$resp") \
    -o /dev/null -X POST "$A/auth/token/revoke-self" || true
  now=$(date +%s)
  ( umask 077; jq --argjson now "$now" 'if .auth.client_token then {token: .auth.client_token, expires_at: ($now + (.auth.lease_duration // 300))} else empty end' "$child" > "$cache" ) 2>/dev/null
  chmod 600 "$cache" 2>/dev/null
  if [[ ! -s $cache ]] || ! jq -e '.token' "$cache" >/dev/null 2>&1; then
    print -u2 "sec: could not create the 300-second write token for $account: $(jq -c '.errors // .' "$child" 2>/dev/null)"
    rm -f "$resp" "$child" "$cache"
    return 1
  fi
  rm -f "$resp" "$child"
  return 0
}

sec() {
  setopt localoptions pipefail  # a read that OpenBao refuses fails the command instead of printing nothing
  local cmd="${1:-}"; (( $# )) && shift
  local usage="usage: sec ls PATH | sec fields PATH | sec get [-c] PATH FIELD | sec set PATH FIELD | sec logout
  PATH is the whole OpenBao path, mount first: kv/dannel/github/ssh"
  [[ $cmd == ls ]] && (( $# == 0 )) && { print -u2 -r -- "$usage"; return 2; }
  local A="$SEC_BAO_ADDR/v1"
  # PATH is the whole OpenBao path, mount first (kv/dannel/github/ssh); KV v2 puts data/ or metadata/ after the mount.
  _sec_url() { local p=${2#/} m; m=${p%%/*}; [[ $p == */* ]] && p=${p#*/} || p=; print -r -- "$A/$m/$1/$p"; }
  _sec_unread() { print -u2 "sec: cannot read $1: no such path, or this login may not read it"; return 1; }

  case $cmd in
    logout)
      local account; account=$(_sec_account)
      [[ -n $account ]] || { print -u2 "sec: no OpenBao account configured; set SEC_ACCOUNT or write it to ${XDG_CONFIG_HOME:-$HOME/.config}/strflt/openbao-account"; return 1; }
      local token_dir; token_dir=$(_sec_token_dir) || return 1
      local cache="$token_dir/sec-write-$account.json"
      if [[ -s $cache ]]; then
        curl -sS -H @<(jq -r '"X-Vault-Token: " + .token' "$cache") -o /dev/null -X POST "$A/auth/token/revoke-self" || true
        rm -f "$cache"
        print -u2 "sec: cleared cached write token for $account"
      else
        print -u2 "sec: no cached write token for $account"
      fi
      return 0 ;;
    set)
      local item=$1 field=$2 v code u="$(_sec_url data "$1")"
      if [[ -t 0 ]]; then read -rs "v?Value for $item $field: "; print -u2
      else v=$(cat; print -n x); v=${v%x}; fi
      while [[ $v == *$'\n' ]]; do v=${v%$'\n'}; done
      [[ -n $v ]] || { print -u2 "sec: empty value; nothing stored"; return 1; }
      local account; account=$(_sec_account)
      [[ -n $account ]] || { print -u2 "sec: no OpenBao account configured; set SEC_ACCOUNT or write it to ${XDG_CONFIG_HOME:-$HOME/.config}/strflt/openbao-account"; unset v; return 1; }
      local token_dir; token_dir=$(_sec_token_dir) || { unset v; return 1; }
      local cache="$token_dir/sec-write-$account.json"
      local attempt=0 fresh=0
      while (( attempt < 2 )); do
        (( attempt++ )); fresh=0
        if ! _sec_cache_valid "$cache"; then
          _sec_login "$A" "$account" "$cache" || { unset v; return 1; }
          fresh=1
        fi
        _sec_body() { jq -n --rawfile v <(print -rn -- "$v") --arg k "$field" '{data: {($k): $v}}'; }
        _sec_cached() { curl -sS -H @<(jq -r '"X-Vault-Token: " + .token' "$cache") "$@"; }
        code=$(_sec_body | _sec_cached -o /dev/null -w '%{http_code}' -H 'Content-Type: application/merge-patch+json' -X PATCH --data @- "$u")
        [[ $code == 404 ]] && code=$(_sec_body | _sec_cached -o /dev/null -w '%{http_code}' -X POST --data @- "$u")
        if [[ $code == 403 || $code == 401 ]] && (( fresh == 0 && attempt == 1 )); then
          rm -f "$cache"
          continue
        fi
        break
      done
      unset v
      [[ $code == 2* ]] || { print -u2 "sec: storing $item $field failed (HTTP $code)"; return 1; }
      local version=$(_sec_cached "$(_sec_url metadata "$item")" | jq -r '.data.current_version // "?"')
      local -a profiles=(${(f)"$(grep -o '^\[profiles\.[^].]*' "$_SEC_MANIFEST" 2>/dev/null | sed 's/^\[profiles\.//')"})
      for p in $profiles; do secretspec -f "$_SEC_MANIFEST" cache clear --profile "$p" >/dev/null 2>&1; done
      print -u2 "sec: $item $field stored (version $version); SecretSpec cache cleared (${#profiles} profiles)"
      return 0 ;;
    ls|fields|get)
      local t
      t=$(jq -n --rawfile r <(_sec_keyring role_id | tr -d '\n') --rawfile s <(_sec_keyring secret_id | tr -d '\n') '{role_id: $r, secret_id: $s}' \
        | curl -sS -X POST --data @- "$A/auth/approle/login" | jq -r '.auth.client_token // empty')
      [[ -n $t ]] || { print -u2 "sec: OpenBao login failed (keyring $SEC_KEYRING_SERVICE, $SEC_BAO_ADDR)"; return 1; }
      # A fresh header per call: a process substitution is a pipe and can be read only once.
      _sec_curl() { curl -sS -H @<(printf 'X-Vault-Token: %s\n' "$t") "$@"; }
      {
        case $cmd in
          ls)     _sec_curl -f -X LIST "$(_sec_url metadata "$1")" | jq -r '.data.keys[]?' || _sec_unread "$1" ;;
          fields) _sec_curl -f "$(_sec_url data "$1")" | jq -r '.data.data // {} | keys[]' || _sec_unread "$1" ;;
          get)
            local clip=0; [[ ${1:-} == -c ]] && { clip=1; shift; }
            [[ -t 1 ]] && clip=1
            local item=$1 field=$2
            if (( clip )); then
              _sec_curl -f "$(_sec_url data "$item")" | jq -j --arg f "$field" '.data.data[$f] // empty' | _sec_copy \
                || { _sec_unread "$item"; return 1; }
              local secs=${SEC_CLIP_SECONDS:-45}
              print -u2 "sec: $item $field copied to the clipboard; cleared in ${secs}s"
              # Detached from stdin, stdout and stderr, so a caller reading this command's output does not wait for it.
              ( sleep $secs; print -rn -- "" | _sec_copy ) </dev/null >/dev/null 2>&1 &!
            else
              _sec_curl -f "$(_sec_url data "$item")" | jq -j --arg f "$field" '.data.data[$f] // empty' || _sec_unread "$item"
            fi ;;
        esac
      } always {
        _sec_curl -o /dev/null -X POST "$A/auth/token/revoke-self"
        unset t
      }
      ;;
    *) print -u2 -r -- "$usage"; return 2 ;;
  esac
}
