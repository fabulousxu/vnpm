"""Byte-for-byte CLI comparisons, using fresh copies of one fixture at identical paths."""

from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass, field
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile


def worker_count():
    """Each worker has an independent fixture. Leave cores available to child processes."""
    cpus = len(os.sched_getaffinity(0)) if hasattr(os, "sched_getaffinity") else os.cpu_count()
    return min(16, max(2, (cpus or 2) // 4))


@dataclass(frozen=True)
class Case:
    args: str | list[str]
    cwd: str = "project"
    files: dict[str, str | bytes] = field(default_factory=dict)
    dirs: tuple[str, ...] = ()
    env: dict[str, str | None] = field(default_factory=dict)
    links: dict[str, str] = field(default_factory=dict)
    executable: tuple[str, ...] = ()


def snapshot(root):
    files = {}
    for path in root.rglob("*"):
        key = str(path.relative_to(root))
        if path.is_symlink():
            files[key] = ("link", os.readlink(path))
        elif path.is_dir():
            files[key] = ("dir",)
        else:
            files[key] = ("file", path.stat().st_mode & 0o777, path.read_bytes())
    return files


def fixture(case, directory, isolated_env):
    env = isolated_env(directory)
    env["npm_config_logs_max"] = "0"
    cwd = directory / case.cwd
    cwd.mkdir(exist_ok=True, parents=True)
    for name in case.dirs:
        (directory / name).mkdir(exist_ok=True, parents=True)
    for name, content in case.files.items():
        dest = directory / name
        dest.parent.mkdir(exist_ok=True, parents=True)
        if isinstance(content, bytes):
            dest.write_bytes(content)
        else:
            dest.write_text(content.replace("{BASE}", str(directory)))
    for name in case.executable:
        (directory / name).chmod(0o755)
    for name, target in case.links.items():
        dest = directory / name
        dest.parent.mkdir(exist_ok=True, parents=True)
        dest.symlink_to(target)
    for key, value in case.env.items():
        if value is None:
            env.pop(key, None)
        else:
            env[key] = value.replace("{BASE}", str(directory))
    return cwd, env


def compare(case, npm, binary, isolated_env):
    args = shlex.split(case.args) if isinstance(case.args, str) else case.args
    cli = ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]
    results = []
    with tempfile.TemporaryDirectory(prefix="pair-", dir=npm.parent) as tmp:
        root = Path(tmp) / "fixture"
        for command in (cli, [binary]):
            root.mkdir()
            cwd, env = fixture(case, root, isolated_env)
            run = subprocess.run([*command, *args], cwd=cwd, env=env, capture_output=True, timeout=40)
            results.append((run.returncode, run.stdout, run.stderr, snapshot(root)))
            shutil.rmtree(root)
    expected, actual = results
    if expected != actual:
        diff = [f"{case!r}"]
        for key, want, got in zip(("exit/signal", "stdout", "stderr"), expected[:3], actual[:3]):
            if want != got:
                diff.append(f"  {key}: npm={want!r}, vnpm={got!r}")
        for name in sorted(expected[3].keys() | actual[3].keys()):
            want, got = expected[3].get(name), actual[3].get(name)
            if want != got:
                diff.append(f"  {name}: npm={want!r}, vnpm={got!r}")
        return "\n".join(diff)


def check_cases(title, cases, npm, binary, isolated_env):
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        diffs = [d for d in pool.map(lambda case: compare(case, npm, binary, isolated_env),
                                      cases) if d]
    if diffs:
        raise SystemExit("\n".join(diffs))
    print(f"{title}: {len(cases)} CLI cases match (exit, stdout, stderr, filesystem).")


def default_prefix_cases():
    # loadGlobalPrefix -> loadDefaults (#loadObject parses the selected path).
    envs = [dict(PREFIX=value) for value in (
        "{BASE}/bin/../app", "relative", ".", "..", "../pkg", "~/local", "~", " ~/staged/ ",
        "foo//../bar", "./δ/目录", r"~\Windows", "${HOME}/app", "${TARGET}/my-prefix",
        "  ", "x/..", "./a:directory", "null", "false", "undefined",
    )]
    for dest in ("", "{BASE}/dest", "./stage", "packaging/../stage", "../relative", "~/build", "${HOME}/stage"):
        envs.extend([{"DESTDIR": dest}, {"PREFIX": "", "DESTDIR": dest},
                     {"PREFIX": "local", "DESTDIR": dest}])
    for extra in envs:
        for cmd in ("prefix --global", "root -g", "config get prefix global-ignore-file", "config list --json"):
            yield Case(cmd, env={"npm_config_prefix": None, "TARGET": "{BASE}/test", **extra})

    # Read a real derived globalconfig inside the fixture. Exercise both
    # variables before allowing the CLI or an npmrc to choose another path.
    for setting, folder in [
        ("../global", "global"), ("./pkg", "project/pkg"), ("~/local", "home/local"),
        ("${HOME}/other", "home/other"), ("{BASE}/opt/root/../dir", "opt/dir"),
    ]:
        for layer in ("none", "user", "env", "cli"):
            files = {f"{folder}/etc/npmrc": "tag=stage\n", "custom/etc/npmrc": "tag=explicit\n"}
            env = {"npm_config_prefix": None, "npm_config_globalconfig": None,
                   "PREFIX": setting, "DESTDIR": "{BASE}/unused"}
            if layer == "user":
                files["home/.npmrc"] = "prefix=../custom\n"
            if layer == "env":
                env["npm_config_prefix"] = "../custom"
            opts = " --prefix=../custom" if layer == "cli" else ""
            for command in ("get tag", "config list", "config get prefix globalconfig", "root -g"):
                yield Case(command + opts, files=files, env=env)


def entry_dash_cases():
    # test/lib/cli/entry.js "non-ascii dash". The command and consumed
    # option values have already left npm.argv when the diagnostic runs.
    odd = "\u2010not-a-dash"
    marks = [chr(c) + "word" for c in (*range(0x2010, 0x2016), 0x2212, 0xfe58, 0xfe63, 0xff0d)]
    yield Case(["scope", odd])
    for flags in ([], ["--"], ["--json"], ["--color=always"], ["--heading=tool"], ["--silent"],
                  ["--usage"], ["--loglevel=error"], ["--force"], ["--unknown-cli"], ["--scope"]):
        yield Case(["root", *flags, *marks, "ordinary", odd, odd])
    for args in ([odd], ["--version", "root", odd], ["root", "--versions", odd], ["root", "--scope", odd],
                 ["root", "--", "", "--", "x"+odd, "\u200f", "\u2016", "\u2213", "\uff0e"]):
        yield Case(args)
    yield Case(["root", odd], env={"npm_config_extension_file": "tool.js"})


def unknown_config_cases():
    # test/lib/base-cmd.js "validateCli" and the scoped CLI display.
    plain = "bogus-user-key=yes\n"
    both = {"home/.npmrc": plain + "@scope:bogus-scoped=no\n"}
    for args in ("prefix", "prefix --strict-npmrc", "prefix --loglevel=error",
                 "config list --strict-npmrc"):
        yield Case(args, files=both)
    for flags in ("", " --json", " --color=always"):
        for strict in ("", "strict-npmrc=true\n"):
            yield Case("prefix --unknown-cli"+flags, files={"home/.npmrc": strict+plain})
        yield Case("prefix --@scope:bogus=yes"+flags)
        yield Case("prefix --strict-npmrc"+flags, env={"npm_config_bogus_env": "yes"})


def command_positionals():
    # test/lib/base-cmd.js: consume an initially unknown option value,
    # then check whether the same value survives as a real positional.
    files = {"project/package.json": '{"name":"release-demo"}'}
    commands = (
        "revoke --id abc123",
        "revoke --id abc123 def456",
        "revoke --id abc123 abc123",
        "revoke abc123 --id abc123",
        "revoke --id=abc123 abc123",
        "revoke --id abc123 --id abc123 abc123",
        "revoke --id abc123 --id def456 abc123",
        "revoke --id abc123 abc123 extra",
        "revoke --id abc123 -- abc123",
        "github --repo abc123 --repository=org/repo abc123 --file ci.yml --allow-publish",
    )
    for cmd in commands:
        subcommand, args = cmd.split(" ", 1)
        for mode in ("", " --json", " --color=always", " --silent"):
            yield Case(f"trust {subcommand} --dry-run{mode} {args}", files=files)


def build_path_cases():
    # npm test/lib/commands/{prefix,root}.js and config/test/index.js, 'finding the local prefix'.
    cases = [Case(args) for args in [
        "prefix", "root", "ro", "pre", "root -g", "--global prefix", "root --location=global",
        "root --json", "prefix --global=false", "root --no-global", "root -- --version",
        "prefix -C ./new/../dir", "root --prefix=../other", "prefix --prefix ~/here",
        "prefix --prefix ./a --prefix ./b", "prefix --location=bad", "prefix --prefix",
        "prefix --prefix --global", "prefix --no-prefix", "root -gl", "root --local",
        "prefix --force", "prefix --workspace a", "root --workspaces --json",
        "prefix -g --workspaces", "root --no-workspaces -w x --json", "root --bad-option",
        "root --bad-option x --other --json", "root --silent --bad-option", "root --workspaces=false",
        "root --unknown x --workspace=b", "prefix --no-global=false", "root --version=false",
    ]]
    for cmd in ("prefix", "root"):
        cases += [
            Case(cmd, "project/a/b", files={"project/package.json": "{}"}),
            Case(cmd, "project/a/b", dirs=("project/node_modules",)),
            Case(cmd, "project/a/b", files={"project/package.json": "{}"},
                 dirs=("project/a/node_modules",)),
            Case(cmd, "project/a/b", files={"project/a/package.json": "{"}),
            Case(cmd, "project/a/b", files={"project/node_modules": "file"},
                 dirs=("project/a/package.json",)),
            Case(cmd, "project/a/b", dirs=("project/deps",),
                 links={"project/a/node_modules": "../deps"}),
            Case(cmd + " --prefix ../c", "project/a/b", files={"project/package.json": "{}"}),
            Case(cmd + " --global", env={"npm_config_prefix": None, "PREFIX": "{BASE}/elsewhere"}),
            Case(cmd + " --global", env={"npm_config_prefix": None}),
            Case(cmd + " --global", env={"npm_config_prefix": None, "DESTDIR": "{BASE}/stage"}),
        ]
    layered = {"project/.npmrc": "global=false\n", "home/.npmrc": "global=true\n",
               "prefix/npmrc": "global=false\n"}
    cases += [
        Case("prefix", files=layered),
        Case("root", files=layered, env={"NPM_CONFIG_GLOBAL": "true"}),
        Case("root --no-global", files=layered, env={"NPM_CONFIG_GLOBAL": "true"}),
        Case("root", files={"home/.npmrc": "global=true\nprefix=~/custom\n"},
             env={"npm_config_prefix": None}),
        Case("root", files={"project/.npmrc": "location=global\n"}),
        Case("prefix", files={"home/.npmrc": "prefix=${HOME}/custom\n",
                              "home/custom/etc/npmrc": "global=true\n"},
             env={"npm_config_prefix": None, "npm_config_globalconfig": None}),
        Case("prefix", files={"project/.npmrc": "userconfig=../alt\n", "alt": "global=true\n"},
             env={"npm_config_userconfig": None}),
        Case("root", files={"project/.npmrc": "prefix=./bad\n"}),
        Case("root", files={"project/.npmrc": "foo=bar\n", "home/.npmrc": "other=1\n"}),
        Case("prefix --strict-npmrc --unknown --json",
             files={"project/.npmrc": "x=1\n", "prefix/npmrc": "y=2\n"}),
        Case("root", env={"npm_config_extension_file": "tool.js"}),
        Case("prefix", env={"npm_config_something": "abc"}),
        Case("root", env={"npm_config_globalconfig": "{BASE}/home/.npmrc"}),
        Case("root", "home", dirs=("home/node_modules",), files={"home/.npmrc": "global=true\n"}),
    ]
    cases.extend(entry_dash_cases())
    cases.extend(unknown_config_cases())
    cases.extend(command_positionals())
    return cases


def path_cases():
    cases = build_path_cases()
    cases.extend(default_prefix_cases())
    return cases


def startup_directories():
    # lib/npm.js creates the cache directory after display setup, version
    # and extension checks. logs-max=0 only disables log files.
    for command in ("cache ls", "prefix", "root", "config list --json", "config get cache",
                    "config get unknown", "completion", "-h", "not-a-command", "",
                    "--version", "-v", "--version=false", "--versions"):
        for level in ("", " --logs-max=0", " --logs-max=-1", " --loglevel=silent"):
            yield Case(command + " --cache=./directory/sub/cache" + level)
        for path in ("./not-a-directory", "./not-a-directory/child"):
            yield Case(command + " --cache=" + path, files={"project/not-a-directory": "keep"})
        yield Case(command, env={"npm_config_cache": "{BASE}/custom/cache"})
    for files in ("extension-file=custom\n", "omit=true\n", "user-agent[]=invalid\n",
                  "user-agent=null\n", "[scope]\nname=bad\n"):
        for cmd in ("--version", "config set tag=next", "root", "root --json"):
            yield Case(cmd + " --cache=./selected", files={"home/.npmrc": files})
    for name in ("_cacache", "_cacache/index-v5", "_cacache/index-v5/00",
                 "_cacache/index-v5/00/11"):
        for query in ("", " fixture", " fixture@latest", " fixture@^1"):
            yield Case("cache ls" + query, files={"cache/" + name: "keep"})
    for cmd in ("--version", "root", "get cache", "config list --json"):
        for data in ("cache=./from-file\n", "cache=./deep/path\nlogs-max=0\n",
                     "cache=~/selected\n", "cache=${HOME}/folder\n"):
            yield Case(cmd, env={"npm_config_cache": None}, files={"home/.npmrc": data})


def usage_cases(docs):
    # test/lib/cli/entry.js "print usage if no params provided", test/lib/base-cmd.js,
    # test/lib/load-all-commands.js and test/lib/commands/{stage,trust}.js.
    commands = [[parent, name] if parent else [name] for parent, name, *_ in docs]
    if len(commands) != 79:
        raise SystemExit("expected 68 commands and 11 subcommands")
    cases = [Case([*command, "--help"]) for command in commands]
    for args in [
        "", ["", "root"], "-h", "-l", "-l --viewer=browser", "--json", "--version=false",
        "--unknown", "help", "help 7", "help --long", "help --viewer browser",
        "i -h", "installTest --usage", "root --bad --help", "root -w foo -h",
        "root -w foo --no-workspaces --help", "stage", "trust --json", "stage unknown",
        "trust github --help --bad", "tru list -h", "stage bad -h --json", "trust --silent",
        "install --usage --json", "prefix -h --force",
    ]:
        cases.append(Case(args))
    return cases


def unknown_cases():
    # test/lib/utils/did-you-mean.js "with package.json", test/lib/npm.js "aliases and typos"
    manifest = '{"name":"pkg","scripts":{"install":"exists","posttest":"exists"},"bin":{"npx":"exists"}}'
    cases = [Case(args) for args in [
        "nistall", "sttest --json", "npxx --silent", "qwuijbo", "thisisnotacommand",
        "birthday", "Install -h", "prefixg --bad", "install- --json", "ve",
        "do", "安装", "😅nstall", "-- nistall", ["a\"b"], "rooot --force", "instll --json",
    ]]
    for cmd in ["nistall", "sttest", "npxx", "qwuijbo"]:
        cases.append(Case(cmd, files={"project/package.json": manifest}))
    for data in [
        "{", "{}", '{"scripts":null,"bin":null}',
        '{"scripts":{"builder":true,"buildz":"one","builda":"two","buildc":"three","buildb":"four"}}',
        '{"scripts":{"build":false,"buildd":"ok"},"bin":{"build":"file","build2":"file"}}',
        '{"bin":["lib/build"]}', '{"name":"@scope/build","bin":"cli.js"}',
        '{"bin":{"./bin/build":"cli.js","buildd":false}}',
        '{"scripts":{"build":"one","buildd":"two","build":"three"}}',
        '\ufeff{"scripts":{"build":"ok"}}',
    ]:
        cases.append(Case("builde --json", "project/sub", files={"project/package.json": data}))
    return cases
