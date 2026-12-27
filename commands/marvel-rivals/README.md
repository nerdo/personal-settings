# marvel-rivals

Starts Marvel Rivals from Steam on Linux, and starts it again when the game's launcher refuses.

Since the 2026-12-11 game update, `MarvelRivals_Launcher.exe` often logs `Failed to start game` about 1 second after it
opens, and exits with no window. From 2026-12-11 to 2026-12-27 that was 15 of 23 starts. The reason is inside the
launcher, which is packed, so this works around it: it runs Steam's own command again after that failure, up to 15
times. A crash, or a game that was played and closed, is never started again.

## Setup

In Steam: Marvel Rivals > Properties > General > Launch Options:

```
SteamDeck=1 /home/nerdo/personal/settings/commands/marvel-rivals/marvel-rivals %command%
```

`SteamDeck=1` makes the launcher start the game with no launcher window. When the launcher is fixed, go back to
`SteamDeck=1 %command%`.

Each refused start writes `marvel-rivals: the launcher refused start …` to
`~/.local/share/Steam/logs/console-linux.txt`. The launcher's own log is `Log/` in the game's folder.

## Tests

`zsh commands/marvel-rivals/marvel-rivals.test.zsh` (also run by `zsh/tests/run`), with a fake launcher that writes
the real one's log lines.
