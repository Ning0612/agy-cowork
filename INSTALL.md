# Installing agy-cowork (for agents)

The user asked you to install this skill. Follow the steps in order, and talk to the user in their own language.
People who want to install it by hand should read the [README](README.md#install) instead.

- You cannot do the steps marked **USER** for them. Stop, tell the user exactly what to do, and continue only after they say it is done.
- If a command fails, stop and report the original output. Do not work around it.
- If a tool is missing, say what is missing and how you would install it, and install it only after the user agrees.

## 1. Get the files

The commands below use Claude Code's skills directory, `~/.claude/skills`. If you are another agent, use the directory you load skills from instead, in every step.

- `~/.claude/skills/agy-cowork` does not exist:
  `git clone https://github.com/Ning0612/agy-cowork.git ~/.claude/skills/agy-cowork`.
- It already exists: do not overwrite or delete it. If you cloned it just now, go on. If `git remote get-url origin` there
  points to this repo and `git status --short` prints nothing, ask the user, run `git pull --ff-only` (being up to date already is fine) and go on. Otherwise stop and tell the user what you found.

## 2. Check the environment

All of these must hold. On Windows, run everything in Git Bash; if there is no `python3`, use `python` in every later step too.

| Needed | How to check |
|---|---|
| `bash`, `git` | `command -v bash git` prints two lines |
| macOS, Linux: GNU `timeout` | `command -v timeout` or `command -v gtimeout` prints a path. If neither does on macOS, `coreutils` is not installed (`brew install coreutils`) |
| Windows: PowerShell 7 | `command -v pwsh` |
| agy CLI | `agy --version`. The login state cannot be checked, so ask the user. If not logged in, **USER**: open an interactive `agy` once and make sure it answers |
| Python 3.9 or later | `python3 --version`. Homebrew, python.org and system pythons are all fine, but not a virtual environment (the installer refuses one) |
| No spaces in the home directory path | `echo "$HOME"` |

## 3. Install the read-only gate

Tell the user what is about to change, and run this only after they agree:

- A hook is added to `~/.gemini/config/hooks.json`, and the gate script is copied to the same directory. It blocks every tool call when agy is started by this skill;
  the user's own use of agy is not affected. Existing hooks are kept. If the file already exists it is backed up first.
- The path of this python is recorded in `~/.claude/.python-interpreter` (a working record that already exists is left alone).

```bash
python3 ~/.claude/skills/agy-cowork/scripts/install_readonly_gate.py
```

The exit code must be 0.

## 4. Verify

```bash
python3 ~/.claude/skills/agy-cowork/scripts/gate_probe.py
```

Exit code 0 means it is installed (nothing is printed on success). Otherwise stop, report the output, and see [references/troubleshooting.md](references/troubleshooting.md).
Without a working gate the skill refuses to run. There is no switch to skip the check, and do not change the scripts to get around it.

## 5. Report

Tell the user where the skill is, which files changed, where the backups are (`hooks.json.bak.*` in the same directory; none if the file did not exist before),
and the exit code of the check. Then tell them:

- From now on, "have agy look at these two files" will use it. If nothing happens, restart the agent.
- What they send for review goes to Google. Credentials and material that must stay on the machine must not be sent.
- To remove the skill, run the installer with `--uninstall` first and delete the directory afterwards.
