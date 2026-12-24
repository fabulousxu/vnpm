"""Check completion as a protocol and as an isolated Bash callback."""

import json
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


def position_cases():
    cases = [["npm","ins"], ["npm","config","li"], ["npm","help","com"], ["npm","config","get","ca"],
             ["npm","--prefix","demo","config","g"], ["npm","completion",""], ["npm","--json","conf"]]
    for words in cases:
        for index in ["", "-2", "-1", " 1 ", "1.0", "1.9", "2.0", "2e0", "-0", "0x2", "0b10", "0o2",
                      "1e3","-Infinity","Infinity","3.5","NaN","bad"]:
            yield candidate(words, index=index, files={"home/.bashrc":"", "home/.zshrc":""})
        for point in ["", "-1", "-2", "-3", " +6", "6.2", "6e0", "0x7", "0b1010", "0o13", "-2.9", "-.8",
                      "-Infinity", "Infinity", "1e6", "bad", "NaN"]:
            yield candidate(words, point=point)
    for sep in [" ","\t","\v","\f","\r","\n","\xa0","\ufeff","\u2003","\u3000"]:
        for line in ["npm|config|get -", "npm|run --", "npm|config|list --", "npm|--json config -"]:
            yield candidate(["npm","config","get",""], line=line.replace("|",sep))


def spelling_cases():
    scripts = {
        "a": "echo short", "a b": "echo space", "a bc": "echo longer", "a\\b": "echo slash",
        "abc": "x" * 29 + "🙂more", "a😀": "x" * 28 + "𝕏last", "a😀b": "y" * 45,
        "a🙂": "x", "a🚀b": "z", "a🪟": "window", "a�": "replacement", "a𝕏": "math",
        "é": "echo e", "e\u0301": "echo accent", "测": "echo one", "测试": "echo two",
        "测试🪟": "echo win", "测试💡": "light", "π": "echo pi", "😀": "happy", "💡": "idea",
        "💡:fix": "fix", "🪟": "other", "𝕏": "x", "start:测试": "测试", "a'🚀": "quote",
    }
    files = {"project/package.json": json.dumps({"name":"local","version":"1.0.0","scripts":scripts})}
    for fish in [False, True]:
        for word in [*scripts, "a\\ b", "'a b'", "'a b", "a b", "'a'🚀", "a🚀", "a𐐀x", "ab ab", "unused"]:
            words = ["npm", "run", word]
            line = " ".join(words)
            for p in range(7, 9 + len(word.encode("utf-16-le")) // 2):
                yield candidate(words, line=line, point=p, files=files, fish=fish)
    for query, raw in [("测试💡","a"), ("a🙂","😀x"), ("ababa","abab"), ("a😀","a🚀"), ("a😀x","😀xy"),
                       ("a测试","测试"), ("xy a b","a\\ b"), ("aaaab","aaab"), ("a'","'a'")]:
        for p in range(8, 10 + len(query.encode("utf-16-le")) // 2):
            yield candidate(["npm","run",raw], line="npm run "+query, point=p, files=files)


def fish_description_cases():
    # lib/commands/run.js takes 30 UTF-16 units of the body. No script runs.
    for pad in ["x", "测", "e\u0301", "🚀"]:
        for n in [0, 1, 13, 14, 15, 16, 27, 28, 29, 30, 31, 45]:
            scripts = {f"task{idx}": pad * n + tail for idx, tail in enumerate(
                ["", "x", "💡", "�", "𐀀", "\U0010ffff", "🌿 more", "\tend", "🚀\nnext", "e\u0301"]
            )}
            files = {"project/package.json": json.dumps({"name": "clip", "scripts": scripts})}
            for fish in [False, True]:
                yield candidate(["npm", "run", "task"], files=files, fish=fish)


def check_completion(npm, binary, isolated_env):
    asset = ROOT / "resources/completion.sh"
    if asset.read_bytes() != (npm / "lib/utils/completion.sh").read_bytes():
        raise SystemExit("shell completion asset differs from the pinned version")
    check_cases("Completion", cases(), npm, binary, isolated_env)
    check_cases("Completion positions", list(position_cases()), npm, binary, isolated_env)
    check_cases("Completion spelling", list(spelling_cases()), npm, binary, isolated_env)
    check_cases("Fish descriptions", list(fish_description_cases()), npm, binary, isolated_env)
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
