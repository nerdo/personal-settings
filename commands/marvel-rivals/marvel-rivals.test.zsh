#!/usr/bin/env zsh
# Tests for the marvel-rivals command (./marvel-rivals), run as Steam runs it: from the game's folder, with Steam's
# command as the arguments. A fake launcher writes the same lines to Log/ that the real one does.
# Run: zsh commands/marvel-rivals/marvel-rivals.test.zsh

set -u

command_dir="${0:A:h}"
failures=0

pass() { print -r -- "ok   - $1" }
fail() { print -r -- "FAIL - $1"; print -r -- "       $2"; (( failures++ )) }
expect() { [[ "$2" == "$3" ]] && pass "$1" || fail "$1" "expected [$3], got [$2]" }

tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT

# play PLAN [LOG]: a new game folder whose launcher does one word of PLAN per start, the last word again after that.
#   refuse  the launcher's bug: it logs the failure and exits    crash  exits 7 and logs nothing    play  starts the game
# LOG is what the launcher log holds before the first start; "none" leaves the folder with no Log/.
play() {
  game="$tmp_dir/game-$(( ++games ))"
  mkdir -p "$game"
  if [[ "${2:-}" != none ]]; then mkdir "$game/Log"; print -r -- "${2:-}" > "$game/Log/log_2026_01_01_00.txt"; fi
  cat > "$game/launcher" <<'FAKE'
#!/usr/bin/env zsh
print -r -- "$*" >> starts
words=(${=PLAN}); n=$(wc -l < starts); word="${words[$n]:-$words[-1]}"
log=Log/log_2026_01_02_00.txt
case $word in
  refuse) print -r -- "x | ERROR | Failed to start game
x | INFO | **** End, return code: -1 ****" >> $log; exit 0 ;;
  crash) exit 7 ;;
  play) [[ -d Log ]] && print -r -- "x | INFO | **** End, return code: 0 ****" >> $log; exit 3 ;;
esac
FAKE
  chmod +x "$game/launcher"
  output="$(cd "$game" && PLAN="$1" MARVEL_RIVALS_RETRY_DELAY=0 "$command_dir/marvel-rivals" ./launcher -a 'b c' 2>&1)"
  exit_status=$?
  starts=$(wc -l < "$game/starts" 2>/dev/null || print 0)
}
games=0

refused='x | ERROR | Failed to start game
x | INFO | **** End, return code: -1 ****'

play refuse
expect "a launcher that always refuses is started 15 times" "$starts" 15
expect "a launcher that always refuses ends with status 1" "$exit_status" 1

play crash
expect "a crash with no refusal in the log is started once" "$starts" 1

play play "$refused"
expect "a refusal logged by an earlier run leaves this run at one start" "$starts" 1

play play none
expect "a game folder with no launcher log is started once" "$starts" 1

output="$("$command_dir/marvel-rivals" 2>&1 </dev/null)"; expect "no command given ends with status 2" "$?" 2

play "refuse refuse play"
expect "two refusals and then a start is three starts" "$starts" 3
expect "the status is the one the last start gave" "$exit_status" 3
expect "each start gets the arguments Steam passed" "$(sort -u "$game/starts")" "-a b c"

# Steam names the game's folder in STEAM_COMPAT_INSTALL_PATH, so the log is found from any folder.
: > "$game/starts"
(cd "$game" && export PLAN="refuse play" MARVEL_RIVALS_RETRY_DELAY=0 STEAM_COMPAT_INSTALL_PATH="$game" && cd / &&
  "$command_dir/marvel-rivals" zsh -c 'cd "$STEAM_COMPAT_INSTALL_PATH" && ./launcher' >/dev/null 2>&1)
expect "a run from another folder reads the log in the folder Steam names" "$(wc -l < "$game/starts")" 2

(( failures == 0 )) || { print -r -- "$failures failed"; exit 1 }
print -r -- "all passed"
