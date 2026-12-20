# secretspec

Dannel's keys, loaded per command from OpenBao (`kv/dannel/…` on `scrts.strflt.com`) instead of exported into every
shell. Names and paths only; values never live in this repository.

- [`secretspec.toml`](secretspec.toml): one profile per command (`claude`, `claude-tsi`, `harness` for omp and dsh,
  `npm` for npm/npx/bun/bunx, `gh`, `jira`, `semgrep`, `spock-me`, `vercel`, `neonctl`), and on-demand profiles no command loads by itself
  (`openai`, `slack`, `coolify`, `github-mcp`): `with_secrets openai <command>`. Login: the `dannel` AppRole login SecretSpec reads from
  the Keychain (`strflt-openbao-dannel`); cache: the keyring, 1 day.
- [`aliases.zsh`](aliases.zsh): `with_secrets PROFILE PROGRAM [ARGS…]`, loaded by `zsh/custom/150-secretspec`;
  `omp` and `dsh` in `zsh/custom/900-aliases` use it.
- The commands that load their own profile are programs, not shell functions, so programs outside zsh (Orca running
  `gh`) get the keys too: `bin/gh`, `npm+`, `npx+`, `bun+`, `bunx+`, `jira+`, `semgrep+`, `spock-me+`, `vercel+` and `neonctl+` link to
  [`commands/with-secrets`](../commands/with-secrets/README.md); `claude` and `claude-tsi` to `commands/claude`. A
  `+` marks keys that are only for a person typing the command: plain `npm` or `bun` runs with no keys. When a command may need auth, run `<program>+` first; the plain program has no keys. `with_secrets PROFILE PROGRAM` is the verbose form, for a one-off or a program with no link yet.
- [`not-exported`](not-exported): the names `zsh/custom/100-secrets` no longer exports.

- [`sec.zsh`](sec.zsh): `sec` to read and change keys in OpenBao without a value on a command line, in history or
  on screen: `sec ls PATH`, `sec fields PATH`, `sec get PATH FIELD` (clipboard at a terminal, cleared after 45 s;
  stdout in a pipe), `sec set PATH FIELD` (from a pipe, `pbpaste | sec set …`, or a hidden prompt; keeps the item's
  other fields and clears SecretSpec's cache), and `sec logout` (revoke and remove the cached write token). Reads
  use the AppRole login in the keyring. Writes log in through `userpass` as the account named by `SEC_ACCOUNT` or
  `~/.config/strflt/openbao-account` (for example `dannel` or `tsi`), ask for that account's OpenBao password at a
  hidden prompt, create a 300-second orphan token with policy `<account>-write` and `default`, revoke the userpass
  login token, and cache the 300-second token in a mode-600 file under `SEC_TOKEN_DIR`, `$XDG_RUNTIME_DIR` or
  `~/.cache/strflt`; later writes reuse it until it expires. PATH is the whole OpenBao path, mount first, and
  nothing is put in front of it: `sec set kv/dannel/neon/app/production DATABASE_URL`. Any path the login may use
  works, not only `kv/dannel/…`; a path it cannot read fails with a message naming the path. Old versions and
  rollback: the web interface or `bao kv rollback`.

To rotate a key: `pbpaste | sec set kv/dannel/<item> <FIELD>`, then check the command that uses it.

To give a command its keys (type `terraform+`, not `with_secrets …`): add a profile named after the command,
with each key and its `refs` (OpenBao item and field), to `secretspec.toml`; add
`ln -s ../commands/with-secrets/with-secrets bin/terraform+` (or `bin/terraform` when other programs must run it with
its keys) and open a new shell. A program sharing another's profile gets a symlink and a row in the table in
`commands/with-secrets/with-secrets` (as `npx`, `bun` and `bunx` share `npm`). Add each name to `not-exported` if it is in `~/.secrets/export/`, and run
`zsh/tests/run`: it fails while a profile has neither a `bin/` command nor a place in its on-demand list.

`with_secrets PROFILE PROGRAM [ARGS…]` is for one-off use: the first word is the profile, the second the program.
Several profiles: `with_secrets openai,slack PROGRAM` (a name in two profiles takes the last one's value).
`with_secrets` alone lists every profile with its key names; `with_secrets harness,claude` alone lists the keys a
command would get with those profiles, and which profile provides each. `sec set` clears the cache; after
changing a key another way: `secretspec -f secretspec/secretspec.toml cache clear --profile <profile>`.

A new machine needs its own `dannel` AppRole secret in its keyring; see strflt-system-administration
`machines/joker/openbao/dannel/`.
