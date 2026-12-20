"""Check completion as a protocol and as an isolated Bash callback."""

from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import Case, check_cases
from reference import ROOT


def candidate(words, *, index=None, point=None, line=None, files=None, fish=False):
    if line is None:
        line = " ".join(words)
    env = {
        "COMP_CWORD": str(len(words) - 1 if index is None else index),
        "COMP_LINE": line,
        "COMP_POINT": str(len(line.encode("utf-16-le")) // 2 if point is None else point),
        "COMP_FISH": "true" if fish else "false",
    }
    return Case(["completion", "--", *words], files=files or {}, env=env)


def cases():
    # test/lib/commands/completion.js, plus static command providers and package scripts.
    values = [Case("completion"), Case("completion --json"),
              Case("completion -- npm", env={"COMP_LINE": "npm", "COMP_CWORD": "1"}),
              Case("completion --bad", files={"home/.npmrc": "bad=1\n"})]
    for word in ["", "conf", "a", "ad", "i", "ins", "com", "compute", "v", "run-", "is", "z"]:
        values.append(candidate(["npm", word]))
    for line in [
        "access ", "access p", "access grant ", "access list ", "access set ", "access get s",
        "'whoami' ", "install --v", "install --no-v", "-- install --", "--registry install",
        "trust github --file value", "trust ", "trust g", "trust github --re", "trust gitlab --pro",
        "trust github --repo", "trust github --yes ", "trust github --file ", "trust github --repo ",
        "install --unknown ", "completion --", "install -- pkg", "install pack", "trust github --",
        "trust github --no-", "trust github --no-no-", "trust gitlab --", "trust circleci --",
        "trust revoke --", "trust list --", "stage ", "stage list --", "stage view --registry ", "stage publish --", "profile enable-2fa ",
        "audit ", "cache ", "config ", "config l", "config get ", "config set fetch", "get w",
        "set he", "config set prefix ", "config list ", "patch ", "token ", "version ", "team ",
        "org ", "dist-tag ", "install-scripts ", "profile ", "help ", "help i", "help foo ",
        "completion ", "completion foo ", "fakename ",
    ]:
        values.append(candidate(["npm", *line.split(" ")]))
    values += [candidate(["npm", "ins"], line="npm install", point=7),
               candidate(["npm", "install"], line="npm inst", point=8),
               candidate(["npm", "trust", "github"], index=3, line="npm trust github "),
               candidate(["npm", "completion", ""], files={"home/.bashrc": "", "home/.zshrc": ""})]
    manifest = {"project/package.json": '{"scripts":{"test":"exit 12","lint":"echo long-command-abcdefghijklmnopqrstuvwxyz","lint:all":"exit 13"}}'}
    for fish in [True, False]:
        for word in ["", "lin", "test", "none"]:
            values.append(candidate(["npm", "run", word], files=manifest, fish=fish))
    return values


def check_completion(npm, binary, isolated_env):
    asset = ROOT / "resources/completion.sh"
    if asset.read_bytes() != (npm / "lib/utils/completion.sh").read_bytes():
        raise SystemExit("shell completion asset differs from the pinned version")
    check_cases("Completion", cases(), npm, binary, isolated_env)
    with tempfile.TemporaryDirectory(prefix="shell-", dir=npm.parent) as tmp:
        fixture = Path(tmp)
        env = isolated_env(fixture)
        env["npm_config_logs_max"] = "0"
        # The callback targets the public name "npm". Here it can only resolve to vnpm.
        (fixture / "npm").symlink_to(binary)
        env["PATH"] = str(fixture)
        emitted = fixture / "completion.sh"
        emitted.write_bytes(subprocess.check_output(
            [binary, "completion"], cwd=fixture / "project", env=env, timeout=30))
        shell = shutil.which("bash")
        if not shell:
            raise SystemExit("bash required for completion protocol smoke test")
        command = r"""
          set -e
          source "$1"
          COMP_WORDS=(npm conf)
          COMP_CWORD=1
          COMP_LINE='npm conf'
          COMP_POINT=8
          _npm_completion
          printf '%s\n' "${COMPREPLY[@]}"
        """
        out = subprocess.check_output(
            [shell, "--norc", "--noprofile", "-c", command, "bash", emitted],
            cwd=fixture / "project", env=env, timeout=30)
        if out != b"config\n":
            raise SystemExit(f"Bash callback did not complete conf: {out!r}")
        print("Bash completion callback passed using an isolated vnpm executable.")
