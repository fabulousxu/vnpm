"""Check completion as a protocol and as an isolated Bash callback."""

from dataclasses import replace
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import Case, check_cases
from help_data import metadata
from reference import ROOT
from check_shell_completion import check as check_callbacks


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
               # completion.js uses COMP_CWORD=2 even though the trailing -- is present.
               candidate(["npm", "--", "install", "--"], index=2),
               candidate(["npm", "version", "major", ""]),
               candidate(["npm", "trust", "github"], index=3, line="npm trust github "),
               candidate(["npm", "completion", ""], files={"home/.bashrc": "", "home/.zshrc": ""})]
    manifest = {"project/package.json": '{"scripts":{"test":"exit 12","lint":"echo long-command-abcdefghijklmnopqrstuvwxyz","lint:all":"exit 13"}}'}
    for fish in [True, False]:
        for word in ["", "lin", "test", "none"]:
            values.append(candidate(["npm", "run", word], files=manifest, fish=fish))
    return values


def config_completion_cases():
    # test/lib/commands/{config,get,set}.js "completion". Exercise the CLI
    # wrapper as well as the config provider. Unlike "rm", "del" is only
    # an execution alias. The first key ends "set" but not "delete".
    for action in ("get", "set", "delete", "rm", "del", "edit", "list", "ls", "fix", "unknown"):
        for suffix in ([""], ["a"], ["audit", ""]):
            yield candidate(["npm", "config", action, *suffix])
    for command in ("get", "set"):
        yield candidate(["npm", command, ""])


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


def benchmark_cases():
    cases = {"short": candidate(["npm", "conf"])}
    for size in [32, 33, 2048, 4096, 8192, 16384, 32768]:
        # Every suffix fails at its final unit. The empty fragment lists commands.
        cases[f"late-{size}"] = candidate(["npm", "a" * size], line="npm " + "a" * (size-1) + "b")
    # A long full match exercises the direct path and must produce nonempty output.
    script = "ab" * 8192
    files = {"project/package.json": '{"name":"local","scripts":{"' + script + '":"echo done"}}'}
    cases["exact-16384"] = candidate(["npm", "run", script], files=files)
    return cases


def long_cursor_cases():
    # A partial match can end in a single high surrogate. The candidate set
    # makes both fragment choice and escaping visible at the CLI boundary.
    for width in [31, 32, 33, 96, 513, 2048]:
        base = "a" * (width - 1)
        cycle = ("ab" * width)[:width]
        scripts = {word: "echo done" for word in [
            "abc", "a", "b", base + "a", base + "b", base + "cc", base + "😀", base + "🚀z",
            cycle, cycle + "more", cycle[:width//2] + "c", cycle + "x"]}
        files = {"project/package.json": json.dumps({"name":"local","version":"1.0.0","scripts":scripts})}
        for raw, query, remove in [
            (base + "a", base + "b", 0), (base + "b", "a" + base + "c", 1),
            (base + "b", "q" + base + "b", 0), (base + "🚀z", "a" + base + "😀", 1),
            (base + "🚀z", base + "😀", 0), (cycle, cycle[1:] + cycle, 1),
            (cycle, cycle + "c" + cycle[:width//2], 0), (cycle, "ab" + cycle, 0),
            (cycle, "xyz", 3), (cycle, cycle[:-1] + "a", 0)]:
            line = "npm run " + query
            point = len(line.encode("utf-16-le")) // 2 - remove
            for fish in [False, True]:
                yield candidate(["npm","run",raw], line=line, point=point, files=files, fish=fish)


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


def directory_cases():
    # test/lib/commands/{install,link}.js, including the final Completion.wrap filter.
    files = {"project/package.json": '{"name":"root","version":"1.0.0"}',
             "project/arborist/package.json": "{}", "project/arborist.txt": "",
             "project/not-a-pkg/other": "", "project/pkgs/foo/package.json": "not json",
             "project/pkgs/fork/package.json": "{}", "project/pkgs/file": "",
             "project/pkgs/foo.txt": "", "project/pkgs/nonempty/other": "",
             "project/pkgs/bar baz/package.json": "{}", "project/pkgs/after\\slash/package.json": "",
             "project/pkgs/💡test/package.json":"{}", "project/pkgs/🪟test/package.json":"{}",
             "project/pkgs/中/package.json": "{}", "project/pkgs/.hidden/package.json":"{}",
             "project/@scope/name/package.json": "{}", "other/pkg/package.json": "{}"}
    links = {"project/pkgs/alias":"foo", "project/pkgs/dangling":"missing",
             "project/pkgs/linked/package.json":"no-target"}
    dirs = ("project/pkgs/dir/package.json", "project/pkgs/empty")
    for name in ("install", "i", "add", "ins", "install-test", "it"):
        for word in ("pkgs/", "pkgs/f", "pkgs/fo", "pkgs/foo", "pkgs/fork", "pkgs/bar",
                     "pkgs/bar\\ b", "'pkgs/bar b'", "pkgs/after\\s", "pkgs/中", "pkgs/💡",
                     "pkgs/.", "pkgs/n", "pkgs/a", "pkgs/ali", "pkgs/dangling", "pkgs/linked",
                     "pkgs/dir", "pkgs/file", "pkgs/empty", "missing/no", "ar", "./ar", "./pkgs/fo",
                     "../other/p", "pkgs//foo", "pkgs/./foo", "pkgs/../pkgs/fo", "@scope/n",
                     "http://packages.invalid/demo", "https://packages.invalid/demo"):
            yield replace(candidate(["npm",name,word], files=files), dirs=dirs, links=links)
        for word in ("pkgs/💡", "pkgs/😀", "pkgs/🪟"):
            yield replace(candidate(["npm",name,word], files=files,
                                    point=len("npm " + name + " pkgs/") + 1), dirs=dirs, links=links)
    modules = "prefix/lib/node_modules/"
    names = ["abc", "abc2", ".bin", ".cache", "_temp", "-foo", "a-b", "bar", "@scope/thing",
             "x/y", "δ", "e\u0301", "é", "💡", "🪟", "𝕏", "😀", "a b", "a\\b"]
    for name in ("link", "ln"):
        for prior in ([], ["--global"], ["another"]):
            for word in ("", "a", "ab", "@", "@scope/", "b", "δ", "'", "💡", "-", "x/", "a\\ ", "missing"):
                yield replace(candidate(["npm",name,*prior,word], files={**files,modules+"file":"x"}),
                              dirs=tuple(modules+n for n in names),
                              links={modules+"broken":"nofile", modules+"sym":"abc"})
        yield candidate(["npm",name,""])


def tree_inputs():
    def project(root, names):
        def manifest(name):
            return json.dumps({"name":name, "version":"1.0.0"})
        files = {root+"/package.json":manifest("root")}
        for key in names:
            files[root+"/node_modules/"+key+"/package.json"] = manifest(key.split("/node_modules/")[-1])
        return files

    here = project("project", ["here", "abc", "here/node_modules/abc", "here/node_modules/dep",
                               "here/node_modules/dep/node_modules/third", "@scope/pkg"])
    prefix = project("prefix", ["other", "a", "other/node_modules/b"])
    shared = project("prefix/lib", ["g", "alpha", "g/node_modules/dep", "g/node_modules/alpha",
                                    "alpha/node_modules/dep", "alpha/node_modules/dep/node_modules/last"])
    return here, prefix, shared


def locale_tree_cases():
    groups = [
        ["alpha","éclair","zebra","æther","Omega","ørbit","test2","test10"],
        ["@scope/å","@scope/z","@scope/a","@scope/測","@scope/é","@scope/k"],
        ["ä","é","éo","eX","A","Éx","éz","e2","a01","a10","a2"],
        ["🚀rocket","γ","a","💡idea","π","中","測","test","Ωmega"],
        ["alpha","élan","x/node_modules/école","x/node_modules/b","a/node_modules/π",
         "a/node_modules/測","a/node_modules/q","a/node_modules/ø","x","a"],
    ]
    for group in groups:
        def project(root):
            files = {root+"/package.json": '{"name":"root","version":"1.0.0"}'}
            for path in group:
                files[root+"/node_modules/"+path+"/package.json"] = json.dumps({
                    "name":path.split("/node_modules/")[-1],"version":"1.0.0"})
            return files
        here = {**project("project"), "prefix/lib/package.json":'{"name":"global","version":"1.0.0"}'}
        shared = project("prefix/lib")
        for cmd in ["ls", "ll", "update", "why", "rebuild", "fund"]:
            for flags, files, frag in [
                ([], here, ""), (["--depth=1"], here, ""), (["--depth=0"], here, ""),
                ([], here, "@scope/"), (["--global"], shared, ""),
                (["--depth=2"], {**here,**shared}, "")]:
                item = candidate(["npm", *flags, cmd, frag], files=files)
                expected = not frag or any(name.startswith(frag) for name in group)
                yield item, expected

def check_locale_trees(npm, binary, isolated_env):
    from concurrent.futures import ThreadPoolExecutor
    from check_cli import worker_count
    from offline_pair import pair

    cases = list(locale_tree_cases())
    if len(cases) != 180 or sum(expected for _,expected in cases) != 156:
        raise AssertionError("incomplete nonempty locale completion fixture set")

    def compare(row):
        i,(case,expected) = row
        a,b = pair(npm,binary,isolated_env,case,i)
        if a != b or a[0] or a[2] or bool(a[1]) != expected:
            raise AssertionError((i,case.args,expected,a[:3],b[:3],a[3]==b[3]))
        if i == 0 and a[1].decode().splitlines() != [
            "æther","alpha","éclair","Omega","ørbit","test10","test2","zebra"]:
            raise AssertionError(("English order",a[1]))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare,enumerate(cases)))
    print(f"Completion locale: {len(cases)} exact comparisons including 156 nonempty outputs.")


def check_installed_shallow(npm, binary, isolated_env):
    # test/lib/utils/installed-shallow.js uses directories without manifests.
    from offline_pair import pair

    dirs = ("project/node_modules/a", "project/node_modules/@scope/b",
            "prefix/lib/node_modules/x", "prefix/lib/node_modules/@scope/y")
    for words, expected in [
        (["npm", "uninstall", ""], ["@scope/y -g", "x -g", "a", "@scope/b"]),
        (["npm", "--global", "uninstall", ""], ["@scope/y", "x"]),
        (["npm", "uninstall", "one", "two", "three", "four", ""], []),
    ]:
        case = replace(candidate(words), dirs=dirs)
        a, b = pair(npm, binary, isolated_env, case, "installed-shallow")
        if a != b or a[0] or a[2] or sorted(a[1].decode().splitlines()) != sorted(expected):
            raise AssertionError((words, expected, a[:3], b[:3], a[3] == b[3]))
    print("Shallow installed completion: scoped local/global and long argument lists match.")


def installed_deep_cases():
    here, prefix, shared = tree_inputs()
    for command in ["ls","list","la","ll","update","up","explain","why","fund","rebuild","rb"]:
        for files in (here,{**here,**prefix},{**here,**shared},{**here,**prefix,**shared}):
            for before,word in [([], ""), ([], "a"), ([], "d"), (["one"], ""), (["--global"], ""),
                                (["--global"], "a"), (["--depth=0"], ""), (["--depth=1"], ""),
                                (["--depth=2"], ""), (["-g","--depth=1"], ""), (["--all"], ""),
                                (["--location=global"], "")]:
                yield candidate(["npm", command, *before, word], files=files)


def tree_selection_cases():
    here, prefix, shared = tree_inputs()
    for here_files in [here, {**here, "prefix/lib/package.json": "{}"},
                       {**here, "prefix/lib/node_modules/.keep":""},
                       {**here, **shared}, {**here, **prefix, **shared}]:
        for args in [[], ["-g"], ["--location=global"], ["--depth=-1"], ["--depth=0"], ["--depth=1"],
                     ["--depth=2"], ["--depth=12"], ["--all"], ["--global","--depth=0"],
                     ["--global","--depth=1"], ["--global","--depth=2"], ["--prefix=."],
                     ["--depth=0","--depth=2"], ["--depth=0.5"]]:
            for word in ["", "a", "d"]:
                yield candidate(["npm",*args,"ls",word], files=here_files)
        for extra in [{"global":"true"}, {"depth":"1"}, {"location":"global"}, {"depth":"-1"},
                      {"all":"true"}, {"global":"true","depth":"4"}]:
            for word in ["","a"]:
                case = candidate(["npm","ls",word], files=here_files)
                yield replace(case,env={**case.env, **{"npm_config_"+k:v for k,v in extra.items()}})


def tree_layout_cases():

    def pkg(name, **extra):
        return json.dumps(dict(name=name, version="1.0.0", **extra))

    common = {"project/package.json":pkg("main"), "prefix/lib/package.json":pkg("shared")}
    for modules, links in [
        ({"project/node_modules/abc/package.json":pkg("ABC"),
          "project/node_modules/abc/node_modules/a/package.json":pkg("a"),
          "project/node_modules/abc/node_modules/abc/package.json":pkg("inner"),
          "project/node_modules/@public/name/package.json":pkg("@public/name")}, {}),
        ({"project/package.json":pkg("app",workspaces=["pkgs/*"]),
          "project/pkgs/a/package.json":pkg("@box/a"), "project/pkgs/b/package.json":pkg("workspace-b"),
          "project/pkgs/a/node_modules/c/package.json":pkg("c")},
         {"project/node_modules/@box/a":"../../pkgs/a", "project/node_modules/workspace-b":"../pkgs/b"}),
        ({"project/package.json":pkg("app",workspaces=["pkgs/*"]),
          "project/pkgs/c/package.json":pkg("c"), "project/pkgs/d/package.json":pkg("other-d")}, {}),
        ({"project/node_modules/bad/package.json":"invalid", "project/node_modules/empty/README":"",
          "project/node_modules/README":"file"}, {"project/node_modules/lost":"../gone"}),
        ({"project/a/package.json":pkg("a"), "project/a/node_modules/b/package.json":pkg("b")},
         {"project/node_modules/direct":"../a", "project/node_modules/alias":"../a"}),
        ({"project/node_modules/"+key+"/package.json":pkg(key) for key in
          ["_z", "k-2","K-1","k-11","a","b-c","@company/item","@company/Z","@company/zz","z"]}, {}),
    ]:
        for args in [[],["--depth=-1"],["--depth=0"],["--depth=1"],["--all"],["--global"],
                     ["--workspaces=false"],["--workspaces"],["--workspace=@box/a"]]:
            for word in ["","a","@"]:
                yield replace(candidate(["npm",*args,"ls",word], files={**common,**modules}),links=links)


def catalog_cases(raw):
    files = {"home/.bashrc":"", "home/.zshrc":"",
             "project/package.json":json.dumps({"name":"commands","scripts":{"a":"example"}}),
             "prefix/lib/package.json":"{}","project/node_modules/local/package.json":"{}"}
    commands = [name for parent, name, *_ in raw["docs"] if not parent] + raw["aliasOrder"]
    for fragment in sorted({name[:i] for name in commands for i in range(len(name)+1)}):
        yield candidate(["npm", fragment])
    for spelling in commands:
        for suffix in ["","a","--","--no-"]:
            yield candidate(["npm", spelling, suffix], files=files)
    for parent,name,*_ in raw["docs"]:
        if parent:
            for suffix in ["", "a", "-", "--", "--no-", "---no-no-"]:
                yield candidate(["npm",*parent.split(),name,suffix], files=files)


def flag_cases(raw):
    flags = {row[0]: row for row in raw["flags"]}
    for parent, name, _, _, refs, _, _, _, local, _ in raw["docs"]:
        if local:
            for ref in refs:
                _, key, _, _, _, aliases, _, _, _ = flags[ref]
                for spelling in [key, *aliases]:
                    words = ["npm", *parent.split(), name]
                    for word in ["--"+spelling, "--no-"+spelling, "-"+spelling, "--no-no-"+spelling]:
                        yield candidate([*words, word])
                    for prior in ["--"+spelling, "--no-"+spelling, "--"+spelling+"=value"]:
                        yield candidate([*words, prior, ""])
    for words in [["npm"], ["npm","abc"], ["npm","ls"], ["npm","config"], ["npm","run"],
                  ["npm","stage","list"], ["npm","trust","github"], ["npm","install","test"]]:
        for word in ["-","--","---","--no","--no--","---no-no-no-", "--no-no-", "--foo=bar", "--no-yes",
                     "--a\nb", "--yes\n", "--\r", "--\u2028","--\u2029", "--\t", "--\v"]:
            yield candidate([*words, word])
            yield candidate([*words, word, ""])


def flow_cases():
    for words in [["npm","config"], ["npm","run"], ["npm","trust","github"], ["npm","stage","list"]]:
        for broken in ["--a\nb", "--x\r", "--a\u2028", "-\u2029b"]:
            for suffix in (["--", broken], ["--", broken, ""], [broken, "--"], [broken, "--no-"],
                           [broken, "--", ""], [broken, "normal", "a"], ["--yes", broken]):
                yield candidate([*words, *suffix])


def check_completion(npm, binary, isolated_env):
    asset = ROOT / "resources/completion.sh"
    if asset.read_bytes() != (npm / "lib/utils/completion.sh").read_bytes():
        raise SystemExit("shell completion asset differs from the pinned version")
    check_cases("Completion", cases(), npm, binary, isolated_env)
    config_actions = list(config_completion_cases())
    if len(config_actions) != 32:
        raise AssertionError(("config action completion coverage", len(config_actions)))
    check_cases("Config action completion", config_actions, npm, binary, isolated_env)
    check_cases("Completion positions", list(position_cases()), npm, binary, isolated_env)
    check_cases("Completion spelling", list(spelling_cases()), npm, binary, isolated_env)
    check_cases("Completion benchmarks", list(benchmark_cases().values()), npm, binary, isolated_env)
    check_cases("Completion long overlaps", list(long_cursor_cases()), npm, binary, isolated_env)
    check_cases("Fish descriptions", list(fish_description_cases()), npm, binary, isolated_env)
    check_cases("Completion directories", list(directory_cases()), npm, binary, isolated_env)
    check_installed_shallow(npm, binary, isolated_env)
    check_cases("Completion installed", list(installed_deep_cases()), npm, binary, isolated_env)
    check_locale_trees(npm, binary, isolated_env)
    check_cases("Completion depth", list(tree_selection_cases()), npm, binary, isolated_env)
    check_cases("Completion tree", list(tree_layout_cases()), npm, binary, isolated_env)
    with tempfile.TemporaryDirectory(prefix="shell-", dir=npm.parent) as tmp:
        fixture = Path(tmp)
        env = isolated_env(fixture)
        env["npm_config_logs_max"] = "0"
        raw = metadata(npm, env)
        for label, generated, expected in (
            ("catalog", catalog_cases(raw), 992), ("options", flag_cases(raw), 536),
            ("terminators", flow_cases(), 112),
        ):
            rows = list(generated)
            if len(rows) != expected:
                raise AssertionError(f"completion {label} inputs: {len(rows)} != {expected}")
            check_cases("Completion " + label, rows, npm, binary, isolated_env)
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
    check_callbacks(npm, binary, ["bash", "bash-helpers"])
