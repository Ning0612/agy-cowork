# agy-cowork

English | [繁體中文](README.zh-TW.md)

[![Tests](https://github.com/Ning0612/agy-cowork/actions/workflows/tests.yml/badge.svg)](https://github.com/Ning0612/agy-cowork/actions/workflows/tests.yml)
[![Python](https://img.shields.io/badge/Python-3.9%2B-blue?logo=python&logoColor=white)](https://www.python.org/)
[![Platform](https://img.shields.io/badge/Platform-macOS%20%7C%20Linux%20%7C%20Windows-lightgrey)](#before-you-use-it)
[![License](https://img.shields.io/badge/License-MIT-green)](LICENSE)

An agent skill that brings in the agy CLI (the Google Antigravity command-line tool, Gemini family) as a **read-only** second or third pair of eyes.
Any agent that can read a `SKILL.md` and run bash can use it: the agent you work with leads and decides, agy gives an independent view.
It helps most when the leading agent runs a different model family. It also works as a third view next to another reviewer such as [codex-cowork](https://github.com/Ning0612/codex-cowork).

It sees only the files you attach. It cannot look for files itself and cannot change any. You can pick the model and effort directly
(`hydrogen` / `helium` / `neon` / `carbon` × `low` to `xhigh`).

## Project Status

Personal tool, built for my own daily reviews and maintained as I use it. Parameters and output may change between versions.
Independent project, not affiliated with or endorsed by Google.

> The skill instructions, most script messages and the `maintenance/` notes are written in Traditional Chinese.
> Your agent reads them and answers in your language.

## Requirements

- The agy CLI, logged in and on your PATH ([Antigravity docs](https://antigravity.google/docs/models))
- `bash`; on macOS and Linux also GNU `timeout` (macOS: `brew install coreutils`); on Windows also PowerShell 7 (`pwsh`)
- Python 3.9 or later

## Install

### Let your agent install it (recommended)

Paste this into Claude Code, Codex or any other agent that can run commands:

```text
Install the agy-cowork agent skill for me: https://github.com/Ning0612/agy-cowork
Put it in your own skills directory (Claude Code: ~/.claude/skills/agy-cowork). If it is not there yet, clone the repo; if it is, do not overwrite it.
Then read INSTALL.md inside it and follow the steps.
Before you change my config files or install other software, tell me what will change and wait for my OK. Stop and wait for me at any step I have to do myself.
```

It follows [INSTALL.md](INSTALL.md) and explains things in your language. This skill installs a hook, so have a look at that file before you paste.

### Install it yourself

The commands on this page use Claude Code's skills directory. For another agent, replace `~/.claude/skills` with the directory that agent loads skills from.

```bash
git clone https://github.com/Ning0612/agy-cowork.git ~/.claude/skills/agy-cowork
python3 ~/.claude/skills/agy-cowork/scripts/install_readonly_gate.py
```

You can replace the first line with `npx skills add Ning0612/agy-cowork -g -a claude-code` ([skills CLI](https://github.com/vercel-labs/skills); `-a` picks the agent),
but that **does not install the gate**, so you still need the second line. Reinstalling that way also deletes your records in `reviews/`.

Do not run the installer with a virtual environment's python: it records the path of the python you use in `~/.claude/.python-interpreter`,
and later checks keep using that one (a working record that already exists is kept). Your home directory path may not contain spaces.
On Windows, run everything in Git Bash, and use `python` if there is no `python3`.

The installer sets up a **read-only gate**: a hook in `~/.gemini/config/hooks.json` that blocks every tool call when agy is started by this skill.
Your own use of agy is not affected. agy's `--sandbox` does not stop it from reading files, so without a working gate the skill refuses to run (exit 3),
and there is no switch to skip the check. If the hook itself breaks, agy runs tools without any error. Every run checks the gate first, but that cannot catch a hook that fails later, during the run. To remove the gate, run the same script with `--uninstall`.

## Usage

After installing, just tell your agent "have agy look at these two files". You can also run it directly:

```bash
AGY_MODEL=neon AGY_EFFORT=medium \
  bash ~/.claude/skills/agy-cowork/scripts/agy_review.sh 'Find the boundary-condition bugs in this file' "$PWD" "$PWD/a.py"
```

For parameters, the model table and how to read results, see [SKILL.md](SKILL.md). For errors, see [references/troubleshooting.md](references/troubleshooting.md).

## Before you use it

- **Your content is sent to the model provider.** Do not send credentials or material that must stay on your machine.
- The gate has been checked with files planted outside the workspace, but not stress-tested with large inputs that push the model to use tools.
- The skill runs the unmodified agy CLI with your own login and never reads its tokens. In December 2026 the [Antigravity terms](https://antigravity.google/terms) (section 6)
  allowed calling it as a tool from another agent. Check the current terms yourself.
- The full output and a log of every call (`slots.csv`) are kept in `reviews/` and contain pieces of your code. The directory is not under version control.
- It has mostly been used from Claude Code. Other agents should work, but have not been tested one by one.
- Tested in December 2026 with agy 1.6.4 on macOS, on Windows 11 with Git Bash and PowerShell 7, and on Ubuntu 24.04 under WSL2.
  Other Linux distributions have not been tried.

## Tests

```bash
bash tests/run_offline.sh                       # uses a fake agy: no login, costs nothing, does not touch your settings (macOS and Linux also need jq, Windows needs pwsh)
pwsh -NoProfile -File tests/test_agy_review.ps1 # Windows only: calls the real agy (install the gate first)
```

GitHub Actions runs `run_offline.sh` on Linux, macOS and Windows for every push to `main` and every pull request.

`maintenance/` holds maintenance notes: interface traps and the evidence behind the model table. You do not need them to use the skill.

## License

[MIT](LICENSE)
