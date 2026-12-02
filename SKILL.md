---
name: vps-claude-env
description: Set up, verify or repair this VPS as a remote document workstation (Claude Code + LibreOffice + Chinese fonts + Python doc libs + Tailscale + sshfs mounts of the user's Windows/Mac). Use when the user asks to install/configure/check the VPS environment, when a mount under /mnt is missing, when a docx/pdf render shows wrong Chinese fonts, or when SSH to the user's local computer or GitHub fails.
---

# vps-claude-env

This repo installs and checks everything with `install.sh`. All personal values live in `config.env` (copied from `config.example.env`, git-ignored). Read `README.md` for the human-facing steps.

## Workflow

1. **Locate the repo.** This skill is a symlink to the repo (`readlink -f ~/.claude/skills/vps-claude-env`); usually `~/vps-claude-env`.
2. **Config.** If `config.env` is missing, copy `config.example.env` and walk the user through the values that differ for this VPS: `PROXY_URL` (needed only if the VPS cannot reach github.com / npmjs.org directly — test with `curl -sI https://registry.npmjs.org`), `REMOTE_HOSTS`, `MOUNTS`. Never print or commit secrets (proxy passwords, Tailscale auth keys).
3. **Diagnose first:** `./install.sh check` (read-only). Only run the modules that failed: `./install.sh <module> ...` (`./install.sh list` shows them). Modules are idempotent.
4. **Hand the manual steps to the user.** The script ends with a numbered "需要你手动完成" list. These are things only the user can do: approve a Tailscale login link, add a public key on their Windows/Mac or GitHub, log in to Claude Code. Relay them verbatim and wait; don't try to work around them.
5. **Re-check** with `./install.sh check` and report what passes and what doesn't.

## Troubleshooting

| Symptom | Likely cause / fix |
|---|---|
| `ls /mnt/work` hangs or "Transport endpoint is not connected" | The local PC is asleep or offline, or the SSH key isn't authorized. Run `ssh -o BatchMode=yes win exit`, check `tailscale status`, then `systemctl restart mnt-work.automount` (use `systemd-escape -p --suffix=automount /mnt/x` for other paths). |
| `ssh win` asks for a password | The key isn't in `administrators_authorized_keys` (admin users) or the file's ACL is wrong. Re-run the `icacls` line `install.sh hosts` printed. |
| Connections to 100.x.x.x time out while a proxy is set | `no_proxy` is missing `100.64.0.0/10`. Fix `NO_PROXY_LIST`, then run `./install.sh proxy`. |
| Rendered PDF uses the wrong Chinese font | `fc-match 仿宋_GB2312` should give FangSong. If the Windows fonts are missing, run `./install.sh fonts_win`. Noto is the fallback. |
| `soffice` killed or hangs on large files | Low memory: check `free -h` and run `./install.sh swap`. Kill stale `soffice.bin` processes. |
| GitHub push denied | Run `ssh -T git@github.com`. If it fails, add `~/.ssh/id_github.pub` at github.com/settings/ssh/new, or run `gh ssh-key add`. |

## Working with files on the local computer (after setup)

The sshfs link runs over Tailscale across the internet and its bandwidth is low (often just 1–2 Mbps of uplink from home). Treat the mount as slow storage:

- Read and write documents (docx/xlsx/pptx/md, small PDFs) directly on the mount. That works fine.
- **Large images, videos, big PDFs:** do the heavy work on the local computer over ssh (resize, extract frames, split), then pull only the small results. Windows example: `ssh win "python script.py ..."`; ffmpeg can run there as well.
- Don't run many parallel reads against the mount, and don't wrap mount reads in a short `timeout` (killed reads leave partial work behind).
- For heavy batch work, copy the inputs to local disk once (e.g. `rsync -a win:... /tmp/work/`), process them there, and write back only the outputs.
- Render to check layout: `soffice --headless --convert-to pdf file.docx`, then `pdftoppm -png -r 60`.
