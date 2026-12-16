#!/usr/bin/env zsh
# Tests for the command functions in ../custom/900-aliases.
# Run: zsh zsh/tests/900-aliases.test.zsh

set -u

script_dir="${0:A:h}"
custom_dir="${script_dir:h}/custom"
failures=0

pass() { print -r -- "ok   - $1" }
fail() { print -r -- "FAIL - $1"; print -r -- "       $2"; (( failures++ )) }

# A fake `claude` and a fake `prime-directive` on PATH give the production
# functions something to reach without invoking the real binaries. The functions
# call `command claude`, which skips shell functions but still searches PATH, so
# the fake is what runs.
tmp_dir="$(mktemp -d)"
trap 'rm -rf "$tmp_dir"' EXIT
mkdir -p "$tmp_dir/bin"
# The corpus files the functions write go to the test's own folder, never the account's cache.
export XDG_CACHE_HOME="$tmp_dir/cache"
dump_file="$tmp_dir/child-env"

# The dump path is baked into the script text rather than passed through the
# environment, because the environment is the thing under test.
prompt_file="$tmp_dir/system-prompt"

cat > "$tmp_dir/bin/claude" <<FAKE
#!/usr/bin/env zsh
print -r -- "ARGS: \$*" > "$dump_file"
env >> "$dump_file"
rm -f "$prompt_file"
[[ "\$1" == --append-system-prompt ]] && { [[ -f "\$2" ]] && cat -- "\$2" || print -r -- "\$2"; } > "$prompt_file"
true
FAKE

cat > "$tmp_dir/bin/prime-directive" <<'FAKE'
#!/usr/bin/env zsh
print -r -- '<prime-directive:document path="/fake.md"> fake corpus'
FAKE

chmod +x "$tmp_dir/bin/claude" "$tmp_dir/bin/prime-directive"
PATH="$tmp_dir/bin:$PATH"

# The harness functions start their program through with_secrets (secretspec/aliases.zsh). SecretSpec reads a
# fixture instead of OpenBao here, holding every name the profiles declare, so no real key is read.
_ss_fixture="$tmp_dir/secretspec-fixture.env"
bun -e "const m = Bun.TOML.parse(await Bun.file('${script_dir:h:h}/secretspec/secretspec.toml').text()); for (const n of new Set(Object.values(m.profiles).flatMap(Object.keys))) console.log(n + '=fx-' + n)" > "$_ss_fixture"
export SECRETSPEC_PROVIDER="dotenv:$_ss_fixture"
source "${script_dir:h:h}/secretspec/aliases.zsh"

# Source the production file. Nothing here re-declares the functions: the file
# under test is the only definition, so a change to it is what these see.
source "$custom_dir/900-aliases"

# Reads one variable out of the environment the fake binary was invoked with.
# Reports the value it found, so a failure names what the path produced rather
# than only that the expected value was absent.
child_env_value() {
  local name="$1"
  local line
  line="$(rg --no-line-number "^${name}=" "$dump_file" 2>/dev/null | head -1)"
  if [[ -z "$line" ]]; then
    print -r -- "<unset>"
  else
    print -r -- "${line#${name}=}"
  fi
}

assert_child_env() {
  local label="$1"
  local name="$2"
  local expected="$3"
  local actual
  actual="$(child_env_value "$name")"

  if [[ "$actual" == "$expected" ]]; then
    pass "$label"
  else
    fail "$label" "$name: expected '$expected', child received '$actual'"
  fi
}

# --- hermetic environment ----------------------------------------------------

# The suite runs in a developer's own shell, where 100-secrets has already
# exported the real TSI_ values. The mapping under test enumerates exactly those
# names, so a failing assertion would print live API keys to the terminal.
# Everything below must see only its own fixtures.
assert_no_real_tsi_vars() {
  local -a leftover
  leftover=(${(ko)parameters[(I)TSI_*]})

  if (( ${#leftover} == 0 )); then
    pass "the suite's visible TSI_ set is exactly its own fixtures"
  else
    # Names only. Printing the values here is the leak this guards against.
    fail "the suite's visible TSI_ set is exactly its own fixtures" \
      "inherited from the real environment: ${leftover[*]}"
  fi
}

for _real in ${(ko)parameters[(I)TSI_*]}; do
  unset "$_real"
done
unset _real

assert_no_real_tsi_vars

# --- what the -tsi command hands to the binary -------------------------------

assert_child_args() {
  local label="$1"
  local expected="$2"
  local actual
  actual="$(head -1 "$dump_file")"
  actual="${actual#ARGS: }"

  if [[ "$actual" == "$expected" ]]; then
    pass "$label"
  else
    fail "$label" "expected args '$expected', binary received '$actual'"
  fi
}

# --- the host's output ceiling in the system prompt ---------------------------

# The model runs prime-directive through its own shell tool, and that tool shows
# output whole only up to the host's ceiling. The CLI cannot see that number, so
# the function that launches the host passes it to `initialize`, which prints it
# inside the CLI's own tags. A notice appended after the corpus sat outside them.
pd_args_file="$tmp_dir/pd-args"
cat > "$tmp_dir/bin/prime-directive" <<FAKE
#!/usr/bin/env zsh
print -r -- "\$*" > "$pd_args_file"
print -r -- '<prime-directive:document path="/fake.md"> fake corpus'
FAKE
chmod +x "$tmp_dir/bin/prime-directive"

assert_init_args_contain() {
  local label="$1"
  local expected="$2"
  local received="<prime-directive never ran>"
  [[ -e "$pd_args_file" ]] && received="$(<"$pd_args_file")"
  if [[ " $received " == *" $expected "* ]]; then
    pass "$label"
  else
    fail "$label" "expected initialize arguments to contain '$expected', received '$received'"
  fi
}

assert_prompt_ends_with() {
  local label="$1"
  local expected="$2"
  local last_line="<no system prompt>"
  local -a prompt_lines
  if [[ -e "$prompt_file" ]]; then
    prompt_lines=("${(@f)$(<"$prompt_file")}")
    last_line="${prompt_lines[-1]}"
  fi

  if [[ "$last_line" == "$expected" ]]; then
    pass "$label"
  else
    fail "$label" "expected last line '$expected', binary received '$last_line'"
  fi
}


rm -f "$pd_args_file"
cp "$tmp_dir/bin/claude" "$tmp_dir/bin/omp"
omp >/dev/null 2>&1
assert_init_args_contain "omp passes --host-max-bytes 42000 --host-max-line-bytes 640 to initialize" \
  "--host-max-bytes 42000 --host-max-line-bytes 640"
assert_prompt_ends_with "omp hands the binary the corpus with nothing appended after it" \
  '<prime-directive:document path="/fake.md"> fake corpus'

# initialize can succeed with the protocol text and no corpus documents (an empty or unready index: two sessions on
# 2026-10-28 started that way). omp refuses it like an empty output.
cp "$tmp_dir/bin/prime-directive" "$tmp_dir/pd-with-documents"
for no_docs in ' ' 'Concerns (0)'; do
  print -r -- "#!/usr/bin/env zsh"$'\n'"print -r -- '$no_docs'" > "$tmp_dir/bin/prime-directive"
  rm -f "$dump_file"
  omp >/dev/null 2>&1
  omp_status=$?
  if (( omp_status != 0 )) && [[ ! -e "$dump_file" ]]; then
    pass "omp refuses an initialize output with no corpus documents ('$no_docs')"
  else
    fail "omp refuses an initialize output with no corpus documents ('$no_docs')" \
      "returned $omp_status; dump file $([[ -e "$dump_file" ]] && print -n written || print -n absent)"
  fi
done
cp "$tmp_dir/pd-with-documents" "$tmp_dir/bin/prime-directive"

# 2026-12-15: nerdo's corpus reached 131,116 bytes, over Linux's 131,072-byte limit for one argument
# (MAX_ARG_STRLEN), and the harness failed with "argument list too long". omp's --append-system-prompt takes a file's
# path and reads the file, so the corpus goes as a file.
cat > "$tmp_dir/bin/omp" <<FAKE
#!/usr/bin/env zsh
rm -f "$prompt_file"
[[ "\$1" == --append-system-prompt && -f "\$2" ]] && cat -- "\$2" > "$prompt_file"
true
FAKE
chmod +x "$tmp_dir/bin/omp"
empty=""
big_corpus="<prime-directive:document path=\"/fake.md\"> ${(l:200000::x:)empty}"
print -r -- "#!/usr/bin/env zsh"$'\n'"print -r -- '$big_corpus'" > "$tmp_dir/bin/prime-directive"
rm -f "$prompt_file"
omp >/dev/null 2>&1
received=0; [[ -e "$prompt_file" ]] && received="$(wc -c < "$prompt_file" | tr -d ' ')"
[[ "$received" == "${#big_corpus}" ]] && pass "omp hands the binary a corpus over the argument limit whole, as a file" \
  || fail "omp hands the binary a corpus over the argument limit whole, as a file" "binary received $received bytes of ${#big_corpus}"
cp "$tmp_dir/pd-with-documents" "$tmp_dir/bin/prime-directive"


# --- dsh (@deepseek-ai/dsh) --------------------------------------------------

# The corpus reaches dsh through the `prime-directive-prompt` plugin mounted in
# the home-level $DSH_HOME/cordis.patch.yml. The plugin runs the prime-directive
# CLI at boot and registers its output as a system-prompt section, so this
# function hands the binary no corpus and runs no prime-directive command. These
# assertions cover what the binary receives, which is the half this file owns.

cat > "$tmp_dir/bin/dsh" <<FAKE
#!/usr/bin/env zsh
print -r -- "ARGS: \$*" > "$dump_file"
env >> "$dump_file"
FAKE
chmod +x "$tmp_dir/bin/dsh"

# Walking skeleton: the binary boots, and the corpus is not in its environment.
dsh >/dev/null 2>&1
assert_child_env "dsh boots the binary with no corpus in its environment, leaving injection to the plugin" \
  PRIME_DIRECTIVE_PROMPT "<unset>"

# No flag is injected, because the launcher has none to inject into.
dsh --profile web >/dev/null 2>&1
assert_child_args "dsh passes its arguments through untouched" \
  "--profile web"

# `web` boots an agent, and that agent gets its corpus from the plugin too.
dsh web --no-open >/dev/null 2>&1
assert_child_env "dsh web boots the binary with no corpus in its environment" \
  PRIME_DIRECTIVE_PROMPT "<unset>"

# `plugin` forwards to pnpm and boots no agent.
dsh plugin add some-package >/dev/null 2>&1
assert_child_env "dsh plugin reaches the binary with no corpus in its environment" \
  PRIME_DIRECTIVE_PROMPT "<unset>"
assert_child_args "dsh plugin reaches the binary with its arguments intact" \
  "plugin add some-package"

# --- dsh Langfuse labelling ------------------------------------------------

# dsh-plugin-langfuse takes its Langfuse environment from cordis config rather
# than from the process environment, so this variable only does anything in
# company with the `metadata.environment` row in
# $DSH_HOME/profiles/web/cordis.patch.yml that reads it. These assertions
# cover the half this file owns: what the binary is invoked with.
#
# The suite runs in a developer's own shell, which may already carry a
# LANGFUSE_TRACING_ENVIRONMENT exported by an outer harness. The default under
# test is only observable when nothing is inherited.
unset LANGFUSE_TRACING_ENVIRONMENT

dsh >/dev/null 2>&1
assert_child_env "dsh labels its traces dsh when the caller names no environment" \
  LANGFUSE_TRACING_ENVIRONMENT dsh

# The same per-invocation override the claude()/omp() functions offer, so one
# session can be filed somewhere else without editing this file.
LANGFUSE_TRACING_ENVIRONMENT=scratch dsh >/dev/null 2>&1
assert_child_env "dsh carries a caller's environment through in place of the default" \
  LANGFUSE_TRACING_ENVIRONMENT scratch

# The plugin, not this function, runs the CLI. A fake CLI that records being run
# and then fails shows both halves: dsh never calls it, and a broken CLI does not
# stop the harness from booting.
cli_ran="$tmp_dir/cli-ran"
cat > "$tmp_dir/bin/prime-directive" <<FAKE
#!/usr/bin/env zsh
: > "$cli_ran"
print -r -- "corpus unreachable" >&2
exit 1
FAKE

rm -f "$cli_ran" "$dump_file"
dsh >/dev/null 2>&1
if [[ ! -e "$cli_ran" ]]; then
  pass "dsh runs no prime-directive command of its own"
else
  fail "dsh runs no prime-directive command of its own" "the prime-directive CLI was invoked"
fi

rm -f "$dump_file"
dsh >/dev/null 2>&1
dsh_status=$?
if (( dsh_status == 0 )) && [[ -e "$dump_file" ]]; then
  pass "dsh boots the binary even when the prime-directive CLI would fail"
else
  fail "dsh boots the binary even when the prime-directive CLI would fail" \
    "returned $dsh_status; dump file $([[ -e "$dump_file" ]] && print -n written || print -n absent)"
fi

# Restore the succeeding fake for anything added after this block.
cat > "$tmp_dir/bin/prime-directive" <<'FAKE'
#!/usr/bin/env zsh
print -r -- '<prime-directive:document path="/fake.md"> fake corpus'
FAKE

if (( failures > 0 )); then
  print -r -- ""
  print -r -- "$failures assertion(s) failed"
  exit 1
fi

print -r -- ""
print -r -- "all assertions passed"
