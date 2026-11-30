# Cerebrum

> OpenWolf's learning memory.

## User Preferences

- Run script commands through `bash -c '...'`. The user's login shell is fish, which has no heredocs (`<<EOF`), no `$?` (uses `$status`), and different quoting, so multi-line or POSIX-style commands fail when sent to it directly.

## Key Learnings

- **Project:** master

## Do-Not-Repeat

- The stage0 VGA console (tty1) is the kernel's own vt (vgacon): use `TERM=linux` (never `xterm`/`vt100`), and set a non-zero terminal size before `dialog` — a 0x0 window size (seen under noVNC) makes dialog draw nothing until the first keypress. Auto-detect by device class (`ttyN` -> `linux`, serial -> `vt100`) and run `resize` (fall back to 80x24) before the menu.
- `dialog` draws its widgets on **stdout** and writes the result to **stderr**. Never call it inside `$(...)` without routing its stdout back to the terminal (save `exec 3>&1`, then `dialog ... >&3`), or the menu UI vanishes into the capture pipe.

## Decision Log
