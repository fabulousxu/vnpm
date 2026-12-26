"""Source and installed entry tests for test/index.js and test/bin/*.js."""

from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot, worker_count
from reference import BIN, ROOT, export_reference, isolated_env
from test_ports import guard

NATIVE = ("vnpm", "vnpx", "vnpm-prefix")
NODE = ["node", "--no-global-search-paths"]


def stage(root):
    shutil.copytree(ROOT / "bin", root / "bin")
    (root / "lib/cli").mkdir(parents=True)
    for name in ("index.js", "package.json", "lib/cli/exit-handler.js"):
        shutil.copy2(ROOT / name, root / name)
    for name in NATIVE:
        shutil.copy2(BIN / name, root / "bin" / name)


def command(root, entry):
    if entry == "main":
        return [*NODE, root]
    if entry == "index":
        return [*NODE, root / "index.js"]
    if entry.startswith("shim-"):
        return [*NODE, root / "bin/npm-shim.js", entry[5:]]
    if entry.endswith(".js"):
        return [*NODE, root / "bin" / entry]
    if entry.startswith("link-"):
        return [root.parent / "global launchers" / entry[5:]]
    return [root / "bin" / entry]


def run(path, case, argv, input_data=b""):
    path.mkdir()
    cwd, env = fixture(case, path, isolated_env)
    result = subprocess.run(guard([], [*argv, *case.args]), cwd=cwd, env=env,
                            input=input_data, capture_output=True, timeout=40)
    files = snapshot(path)
    shutil.rmtree(path)
    return result.returncode, result.stdout, result.stderr, files


def project(args):
    pkg = {
        "name": "test-launcher", "version": "1.0.0",
        "scripts": {
            "argv": "node -e 'console.log(JSON.stringify(process.argv.slice(1)))' --",
            "child": 'test -x "$npm_execpath" && node "$npm_execpath" --version && "$npm_execpath" --version',
            "status": "exit 23", "term": "kill -TERM $$",
            "stdin": 'node -e \'process.stdout.write(require("fs").readFileSync(0))\'',
        },
    }
    return Case(args, files={"project/package.json": json.dumps(pkg)})


def samples(source):
    odd = ["", "a b", "引号\"'", r"a\b", "$(echo BAD)", ";exit 3", "--", "-m", "x=y"]
    npm = [["--version"], ["ls", "-h"], ["get", "tag"], ["root"], ["prefix", "-g"],
           ["pkg", "get", "name", "--json"], ["run", "--silent", "status"],
           ["run", "--silent", "term"], ["run", "--silent", "argv", "--", *odd],
           ["run", "--silent", "child"], ["run", "--silent", "stdin"], ["wrong-command", "--json"]]
    npx = [["--version"], ["--call=echo hello"], ["--no-install", "-c", "echo noinstall"],
           ["--call=exit 17"], ["--call=cat"], ["--", "node", "-e", "console.log('ok')"]]
    for entry in ["main", "index", "npm-cli.js", "npm", "shim-npm", *([] if source else ["link-npm"])]:
        for args in npm:
            yield entry, "npm", project(args)
    for entry in ["npx-cli.js", "npx", "shim-npx", *([] if source else ["link-npx"])]:
        for args in npx:
            yield entry, "npx", project(args)


def global_links(root):
    directory = root.parent / "global launchers"
    directory.mkdir()
    for name in ("npm", "npx"):
        link = directory / name
        link.symlink_to(os.path.relpath(root / "bin" / name, directory))


def check_entries(npm, app, *, source):
    rows = list(samples(source))

    def compare(row):
        entry, name, case = row
        stdin = b"stdin: punctuation ' $ & \x00\n"
        with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            path = Path(tmp) / "same initial project"
            reference = entry if entry in ("main", "index") or entry.startswith("shim-") else name + "-cli.js"
            expected = run(path, case, command(npm, reference), stdin)
            actual = run(path, case, command(app, entry), stdin)
            if expected != actual:
                raise AssertionError(f"{app!s} {entry} {case.args}: {expected!r} != {actual!r}")

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, rows))
    return len(rows)


def relative_entries(npm, app, tmp):
    count = 0
    odd = ["", "two words", "换行\n", "π", "$x", "a\\b", "--"]
    for program in ("npm", "npx"):
        actual = str(app / "bin" / program)
        rows = [
            ("tools/" + program, {"tools/" + program: actual}),
            ("tools/" + program, {"tools/" + program: "../app/bin/" + program, "app": str(app)}),
            ("./local/" + program, {"local/" + program: "../tools/name\n", "tools/name\n": actual}),
            ("tools/" + program, {"tools/" + program: "nested/" + program,
                                  "tools/nested/" + program: "../../dir\n/entry", "dir\n/entry": actual}),
            ("tools/" + program, {"tools/" + program: "../lib/../entry", "entry": actual, "lib": "tools"}),
        ]
        for cdpath in ("", ".", "{BASE}/project", "{BASE}/empty:{BASE}/project"):
            for entry, links in rows:
                for args in [["--version"], ["run", "--silent", "argv", "--", *odd]
                             if program == "npm" else ["--call=cat"]]:
                    source = project(args)
                    case = Case(args, files=source.files, env={"CDPATH": cdpath},
                                links={"project/" + path: target for path, target in links.items()})
                    raw = b"literal stdin \0 \t\nline2\n"
                    fixture_dir = tmp / "relative project"
                    expected = run(fixture_dir, case, command(npm, program + "-cli.js"), raw)
                    result = run(fixture_dir, case, [entry], raw)
                    if result != expected:
                        raise AssertionError((program, entry, args, cdpath, expected, result))
                    count += 1
    if count != 80:
        raise AssertionError(("relative entry coverage", count))
    return count


def prefixes(npm, app):
    cases = [
        Case([]), Case(["--prefix", "ignored", "--bad-option", "--global"]),
        Case(["--prefix=/ignored"], env={"npm_config_prefix": "{BASE}/custom dir"}),
        Case([], env={"npm_config_prefix": None, "PREFIX": "{BASE}/preferred"}),
        Case([], files={"home/.npmrc": "prefix={BASE}/prefix with a space\n"}, env={"npm_config_prefix": None}),
        Case([], files={"project/.npmrc": "prefix={BASE}/project-prefix\n"}, env={"npm_config_prefix": None}),
        Case([], env={"npm_config_prefix": None, "PREFIX": None, "DESTDIR": "{BASE}/dest"}),
    ]
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        path = Path(tmp) / "project"
        for case in cases:
            a, b = [run(path, case, command(s, "npm-prefix.js")) for s in (npm, app)]
            if a != b or a[0] != 0:
                raise AssertionError((case, a, b))
    return len(cases)


def prefix_failures(npm, app, raw):
    # test/bin/{npm-prefix,npm-shim}.js and test/lib/cli/global-prefix.js.
    # Point the user and global layers at one real file. No mock replaces
    # the config reader. Only the Node implementation prints a JS stack.
    case = Case(["--version"], files={"project/package.json": "{}", "home/.npmrc": "fund=false\n"},
                env={"npm_config_globalconfig": "{BASE}/home/.npmrc"})
    entries = ("npm-prefix.js", "shim-npm", "shim-npx")
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        path = Path(tmp) / "failed prefix"
        path.mkdir()
        fixture(case, path, isolated_env)
        initial = snapshot(path)
        shutil.rmtree(path)
        msg = (f'Error: double-loading config "{path}/home/.npmrc" as "global", '
               'previously loaded as "user"\n').encode()
        config = npm / "workspaces/config/lib/index.js"
        for entry in entries:
            launcher = "npm-prefix.js:13:17" if entry == "npm-prefix.js" else "npm-shim.js:19:14"
            stack = (f"    at #loadObject ({config}:639:13)\n"
                     f"    at {config}:754:32\n"
                     f"    at async #loadFile ({config}:746:5)\n"
                     f"    at async Config.load ({config}:272:5)\n"
                     f"    at async module.exports ({npm}/lib/cli/global-prefix.js:23:3)\n"
                     f"    at async main ({npm}/bin/{launcher})\n").encode()
            trailer = b"" if entry == "npm-prefix.js" else b"Could not determine Node.js install directory\n"
            for name, tree, frames in (("npm", npm, stack), ("vnpm", app, b"")):
                code, out, err, files = run(path, case, command(tree, entry))
                target = raw / entry / name
                target.mkdir(parents=True)
                (target / "status").write_text(str(code))
                (target / "stdout").write_bytes(out)
                (target / "stderr").write_bytes(err)
                if (code, out, err, files) != (1, b"", msg + frames + trailer, initial):
                    raise AssertionError((target, code, out, err, files))
    return len(entries)


def removed_api(npm, app):
    probe = """
      const root=process.argv[1]
      const same=require.resolve(root)===require.resolve(root+'/index.js')
      try { require(root) } catch(e) {
        console.log(JSON.stringify([same, e.name, e.message]))
        process.exit(0)
      }
      process.exit(2)
    """
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        path = Path(tmp) / "project"
        a, b = [run(path, Case([]), [*NODE, "-e", probe, s]) for s in (npm, app)]
        if a != b or a[0] != 0 or json.loads(b[1]) != [
                True, "Error", "The programmatic API was removed in npm v8.0.0"]:
            raise AssertionError((a, b))


def check_selection(app, tmp):
    path = tmp / "check"
    # A real native file in a synthetic prefix records which entry was used.
    fake = '#!/bin/sh\nprintf "%s\\n" "selected-${0##*/}" "$@"\n'
    count = 0
    for name in ("npm", "npx"):
        for layout in ("node_modules", "lib/node_modules"):
            for package in ("vnpm", "npm"):
                for mode in ("valid", "stale", "symlink", "redirect", "project", "missing"):
                    dest = ("project" if mode == "project" else "prefix") + "/" + layout + "/" + package + "/bin/"
                    native = dest + "v" + name
                    files = {dest + file: (app / "bin" / file).read_bytes()
                             for file in ("launcher.cjs", "npm-cli.js", "npx-cli.js")}
                    if mode == "stale":
                        files[dest + "launcher.cjs"] += b"// changed\n"
                    links = {}
                    if mode == "symlink":
                        files["project/shadow"] = fake
                        links[native] = str(path / "project/shadow")
                        exe = ("project/shadow",)
                    else:
                        files[native] = fake
                        exe = (native,)
                    if mode == "redirect":
                        links[dest[:-1]] = str(path / "project/shadow")
                        files = {k.replace(dest, "project/shadow/"): v for k, v in files.items()}
                        exe = ("project/shadow/v" + name,)
                    if mode == "missing":
                        del files[native]
                        exe = ()
                    env = {}
                    if mode == "project":
                        files["project/.npmrc"] = "prefix={BASE}/project\n"
                        env["npm_config_prefix"] = None
                    case = Case(["--version"], files=files, executable=exe, links=links, env=env)
                    code, out, err, _ = run(path, case, command(app, "shim-" + name))
                    want = (f"selected-v{name}\n--version\n".encode()
                            if mode == "valid" and package == "vnpm" else b"12.2.3\n")
                    diagnostic = (f"npm error config prefix cannot be changed from project config: "
                                  f"{path}/project/.npmrc.\n").encode() if mode == "project" else b""
                    if code or out != want or err != diagnostic:
                        raise AssertionError((name, layout, package, mode, code, out, err))
                    count += 1
    return count


def check_precedence(app, tmp):
    """Two installed layouts, including incomplete launchers and fallback to own."""
    path = tmp / "selection matrix"
    wrappers = ("launcher.cjs", "npm-cli.js", "npx-cli.js")
    original = {file: (app / "bin" / file).read_bytes() for file in wrappers}
    modes = ("ok", "missing", "directory", "no-bit", "link", "old-bridge",
             "old-npm", "old-npx", "no-npx")

    def trial(name, direct, unix, source):
        files = {}
        links = {}
        permissions = []
        command_name = "npx" if name == "npx" else "npm"
        binary = "v" + command_name
        chosen = None
        for slot, mode, code in [("node_modules", direct, 21), ("lib/node_modules", unix, 22)]:
            root = "prefix/" + slot + "/vnpm/bin/"
            for file, data in original.items():
                files[root + file] = data
            for flag, file in zip(("old-bridge", "old-npm", "old-npx"), wrappers, strict=True):
                if mode == flag:
                    files[root + file] += b"// stale\n"
            if mode == "no-npx":
                del files[root + "npx-cli.js"]
            native = root + binary
            body = f'#!/bin/sh\nprintf "%s\\0" "{slot}" "${{0##*/}}" "$@"\nexit {code}\n'
            if mode == "directory":
                files[native + "/child"] = body
            elif mode == "link":
                files[native + "-other"] = body
                permissions.append(native + "-other")
                links[native] = binary + "-other"
            elif mode != "missing":
                files[native] = body
                if mode != "no-bit":
                    permissions.append(native)
            eligible = mode == "ok" or (mode in ("old-npx", "no-npx") and command_name == "npm")
            if eligible and chosen is None:
                chosen = native, slot, code
        env = {}
        if source == "PREFIX":
            env = {"npm_config_prefix": None, "PREFIX": "{BASE}/prefix"}
        if source == "home":
            env = {"npm_config_prefix": None}
            files["home/.npmrc"] = "prefix={BASE}/prefix\n"
        case = Case([], files=files, executable=tuple(permissions), links=links, env=env)
        target = path / chosen[0] if chosen else app / "bin" / binary
        expected = (0, (json.dumps(str(target), ensure_ascii=False) + "\n").encode(), b"")
        selected = run(path, case, [app / "bin/vnpm-prefix", "--select", name])
        if selected[:3] != expected:
            raise AssertionError(("launcher path", name, direct, unix, source, expected, selected[:3]))
        actual = run(path, case, [*command(app, "shim-" + name), "--version"])
        if chosen:
            _, slot, code = chosen
            expected = (code, f"{slot}\0{binary}\0--version\0".encode(), b"")
        else:
            expected = (0, b"12.2.3\n", b"")
        if actual[:3] != expected or selected[3] != actual[3]:
            raise AssertionError(("launcher execution", name, direct, unix, source, expected, actual[:3]))

    count = 0
    for name in ("npm", "npx"):
        for direct in modes:
            for unix in modes:
                trial(name, direct, unix, "config")
                count += 1
    for name in ("npm", "npx", "", "Npx", "npx-cli.js", "npx "):
        for source in ("PREFIX", "home"):
            for direct, unix in [("ok", "ok"), ("no-npx", "ok"), ("no-bit", "missing")]:
                trial(name, direct, unix, source)
                count += 1
    if count != 198:
        raise AssertionError(count)
    print(f"Launcher precedence: {count} exact paths and executions in two simultaneous layouts.")


def failures(tmp):
    app = tmp / "incomplete"
    shutil.copytree(ROOT / "bin", app / "bin")
    directory = tmp / "fixture"
    for name in ("npm", "npx"):
        case = Case(["--version"], files={"trap/" + name: "#!/bin/sh\ntouch used-system\n"},
                    executable=("trap/" + name,), env={"PATH": "{BASE}/trap:" + os.environ["PATH"]})
        code, out, err, files = run(directory, case, command(app, name))
        if (code != 1 or out or b"missing v" + name.encode() not in err or
                any(f.endswith("used-system") for f in files)):
            raise AssertionError((name, code, out, err, files))


def shell_layout(npm, app, tmp):
    """Mirror test/bin/windows-shims.js's launcher layout using Bash on Linux."""
    root = app.parent.parent
    path = tmp / "wrapper project"
    count = 0
    for suffix in ("", ".ps1", ".cmd"):
        a, b = [(app / "bin" / (name + suffix)).read_bytes() for name in ("npm", "npx")]
        if {(x, y) for x, y in zip(a, b, strict=True) if x != y} != {(ord("m"), ord("x"))}:
            raise AssertionError(f"inconsistent shims with suffix {suffix!r}")
    for name in ("npm", "npx"):
        shutil.copy2(app / "bin" / name, root / name)
    for node in (None, "node", "node.exe"):
        if node:
            (root / node).symlink_to(shutil.which("node"))
        for entry, name, case in samples(True):
            if entry != name:
                continue
            stdin = b"stdin: punctuation ' $ & \x00\n"
            expected = run(path, case, command(npm, name + "-cli.js"), stdin)
            actual = run(path, case, [root / name], stdin)
            if expected != actual:
                raise AssertionError((node, name, case, expected, actual))
            count += 1
    return count


def shell_conversion(npm, tmp):
    """test/bin/windows-shims.js layout, using real Bash and controlled path tools."""
    root = tmp / "Node 安装 'space'"
    root.mkdir()
    converted = tmp / "converted tree"
    converted.symlink_to(root, target_is_directory=True)
    for package in ("npm", "vnpm"):
        shim = root / "node_modules" / package / "bin/npm-shim.js"
        shim.parent.mkdir(parents=True)
        shim.touch()

    def record(tag):
        return (f'#!/bin/bash\nprintf "%s\\0" "{tag}" "$@"\n'
                'cat\nexit 23\n')

    convert = ('#!/bin/bash\nprintf "%s\\0" "${0##*/}" "$@" >&2\n'
               'if [[ -n "$FAIL" ]]; then exit 17; fi\nprintf "%s\\n" "$CONVERTED"\n')
    tools = {"tools/node": record("path"), "tools/cygpath": convert, "tools/wslpath": convert}
    options = [
        ("msys", {}, False),
        ("msys2", {"MSYS_NO_PATHCONV": ""}, True),
        ("msys", {"MSYS_NO_PATHCONV": "1"}, True),
        ("msys", {"MSYS2_ARG_CONV_EXCL": ""}, True),
        ("msys", {"MSYS2_ARG_CONV_EXCL": "*"}, True),
        ("msys", {"MSYS_NO_PATHCONV": "0", "MSYS2_ARG_CONV_EXCL": "/x"}, True),
        ("cygwin", {}, True),
        ("cygwin-x86_64", {"MSYS2_ARG_CONV_EXCL": "*"}, True),
    ]
    args = ["", "a b", "中'文", "a\nb", r"c:\p\q", "$HOME", "*", "--", "-v"]
    stdin = b"stdin\x00tail\n"
    def frame(*parts):
        return b"".join(os.fsencode(field) + b"\0" for field in parts)

    paired = own = 0
    for layout in [(), ("node",), ("node.exe",), ("node", "node.exe")]:
        chosen = "node.exe" if "node.exe" in layout else "node" if layout else "path"
        for file in layout:
            (root / file).write_text(record(file))
            (root / file).chmod(0o755)
        for name in ("npm", "npx"):
            entry = root / name
            for system, flags, required in options:
                for fail in (False, True):
                    # When conversion is disabled even a failing converter must not run.
                    env = {"OSTYPE": system, "PATH": "{BASE}/tools:/bin", "FAIL": "1" if fail else "",
                           "CONVERTED": str(converted), **flags}
                    case = Case(args, files=tools, executable=tuple(tools), env=env)
                    calls = frame("cygpath", "-w", root) if required else b""
                    results = []
                    for src, package in [(npm, "npm"), (ROOT, "vnpm")]:
                        shutil.copy2(src / "bin" / name, entry)
                        raw = run(tmp / "windows", case, [entry], stdin)
                        base = converted if required else root
                        shim = base / "node_modules" / package / "bin/npm-shim.js"
                        expected = ((1, b"", calls) if required and fail else
                                    (23, frame(chosen, shim, name, *args) + stdin, calls))
                        if raw[:3] != expected:
                            raise AssertionError((package, layout, name, env, expected, raw[:3]))
                        results.append(raw[3])
                    if results[0] != results[1]:
                        raise AssertionError(("Bash side effects", layout, name, env, results))
                    paired += 1
            # WSL uses a different prefix lookup upstream. Inspect only the
            # vnpm dispatch, including the entire converted file argument.
            shim = root / "node_modules/vnpm/bin/npm-shim.js"
            for fail in (False, True):
                env = {"OSTYPE": "linux-gnu", "PATH": "{BASE}/tools:/bin", "FAIL": "1" if fail else "",
                       "CONVERTED": r"C:\Node 安装\bin\npm-shim.js"}
                case = Case(args, files=tools, executable=tuple(tools), env=env)
                raw = run(tmp / "wsl", case, [entry], stdin)
                windows = chosen == "node.exe"
                calls = frame("wslpath", "-w", shim) if windows else b""
                script = env["CONVERTED"] if windows else shim
                expected = ((1, b"", calls) if windows and fail else
                            (23, frame(chosen, script, name, *args) + stdin, calls))
                if raw[:3] != expected:
                    raise AssertionError(("WSL", layout, name, env, expected, raw[:3]))
                own += 1
        for file in layout:
            (root / file).unlink()
    source = 0
    for name in ("npm", "npx"):
        entry = root / name
        linked = tmp / ("global-" + name)
        linked.symlink_to(entry.relative_to(tmp))
        js = name + "-cli.js"
        (root / js).touch()
        for system, flags, required in options:
            for fail in (False, True):
                env = {"OSTYPE": system, "PATH": "{BASE}/tools:/bin", "FAIL": "1" if fail else "",
                       "CONVERTED": str(converted), **flags}
                case = Case(args, files=tools, executable=tuple(tools), env=env)
                calls = frame("cygpath", "-w", root) if required else b""
                script = (converted if required else root) / js
                expected = ((1, b"", calls) if required and fail else
                            (23, frame("path", script, *args) + stdin, calls))
                raw = run(tmp / "source", case, [linked], stdin)
                if raw[:3] != expected:
                    raise AssertionError(("MSYS source link", name, env, expected, raw[:3]))
                source += 1
    if (paired, own, source) != (128, 16, 32):
        raise AssertionError((paired, own, source))
    print(f"Bash path conversion: {paired} MSYS/Cygwin pairs, {own} WSL dispatch and {source} source links.")


def platform_dispatch(npm, app, tmp):
    probe = ROOT / "scripts/js/launcher-platform.cjs"
    project_dir = tmp / "js dispatch"
    result = run(project_dir, Case([]), [*NODE, probe, app])
    expected = b'{"supervised":84,"synchronous":60,"missing":24,"failed":16}'
    if result[:3] != (0, expected, b""):
        raise AssertionError(("platform dispatch", result[:3]))

    # Also exercise the real synchronous fallback with stdio, signals,
    # subprocesses and files. Only the first Node launcher lacks execve.
    preload = tmp / "without execve.cjs"
    preload.write_text("'use strict'\ndelete process.execve\n")
    count = 0
    for entry, name, case in samples(True):
        if not entry.startswith("shim-"):
            continue
        data = b"stdin: punctuation ' $ & \x00\n"
        ref = run(project_dir, case, command(npm, name + "-cli.js"), data)
        argv = [*NODE, "--require", preload, app / "bin/npm-shim.js", name]
        actual = run(project_dir, case, argv, data)
        if actual != ref:
            raise AssertionError(("sync launcher", entry, case, ref, actual))
        count += 1
    if count != 18:
        raise AssertionError(count)
    print(f"Launcher platform: 184 simulated JS checks and {count} live spawnSync pairs.")


def node_gyp(tmp):
    # Compatibility path used by Yarn 1.x. Use a controlled script, never run a build.
    app = tmp / "gyp fixture"
    directory = app / "bin/node-gyp-bin"
    shutil.copytree(ROOT / "bin/node-gyp-bin", directory)
    for name in ("node-gyp", "node-gyp.cmd"):
        contents = (directory / name).read_text().replace("\\", "/")
        if ("npm_config_node_gyp" not in contents or
                "/../../node_modules/node-gyp/bin/node-gyp.js" not in contents):
            raise AssertionError(contents)
    default = app / "node_modules/node-gyp/bin/node-gyp.js"
    default.parent.mkdir(parents=True)
    custom = app / "custom gyp.js"
    args = ["", "two words", "a'b", "引号", "--"]
    for file in (default, custom):
        file.write_text("console.log(JSON.stringify(process.argv.slice(1))); process.exitCode = 13")
        env = {} if file == default else {"npm_config_node_gyp": str(custom)}
        result = run(tmp / "project", Case(args, env=env), [directory / "node-gyp"])
        if result[:3] != (13, (json.dumps([str(file), *args], ensure_ascii=False,
                                         separators=(",", ":")) + "\n").encode(), b""):
            raise AssertionError(result)


def help_cases():
    for env in ({"LC_ALL": "C"}, {"LANG": "zh_CN.UTF-8"}, {"LC_ALL": "en_US.utf8"},
                {"LC_ALL": "C", "LANG": "C.UTF-8"}, {"LC_CTYPE": "C.UTF-8", "LANG": "C"}):
        for args in (["ls", "--help"], ["ll", "--help"], ["fund", "-h"], ["-l"]):
            for flags in ([], ["--unicode"], ["--no-unicode"]):
                yield Case(args + flags, files={"project/.npmrc": "unicode=false\n"}, env=env)


def versioned(tmp):
    # Only the compatibility fixture has the upstream name. Exercise a
    # version change on a separate Git export through npm's own command.
    oracle = tmp / "version reference"
    export_reference(oracle)
    app = tmp / "installed version"
    stage(app)
    package = json.loads((app / "package.json").read_bytes())
    path = tmp / "version check"
    info = json.dumps({
        "name": "npm", "version": "999.0.0",
        "scripts": {"agent": 'echo "$npm_config_npm_version" "$npm_config_user_agent"'},
    })
    count = 0
    for release in ("12.3.4", "12.3.4-pre.6", "14.0.0-rc.0"):
        with tempfile.TemporaryDirectory(dir=tmp) as td:
            env = isolated_env(Path(td))
            env["npm_config_logs_max"] = "0"
            result = subprocess.run(guard([], [*command(oracle, "main"), "version", release,
                                               "--no-git-tag-version", "--ignore-scripts"]),
                                    env=env, cwd=oracle, capture_output=True, timeout=40)
            if result.returncode or json.loads((oracle / "package.json").read_bytes())["version"] != release:
                raise AssertionError((result, release))
        (app / "package.json").write_text(json.dumps({**package, "name": "npm", "version": release}))
        for entry, args in (("main", ["--version"]), ("npm", ["version", "--json"]),
                            ("npx", ["--version"]), ("npm", ["get", "npm-version"]),
                            ("npm", ["run", "--silent", "agent"]), ("npm", ["--versions", "--json"])):
            ref_entry = entry + "-cli.js" if entry in ("npm", "npx") else entry
            case = Case(args, files={"project/package.json": info})
            a = run(path, case, command(oracle, ref_entry))
            b = run(path, case, command(app, entry))
            if a != b or a[0] or release.encode() not in a[1]:
                raise AssertionError((entry, args, a, b))
            count += 1
        for env, files in (({"npm_config_npm_version": "1.0.0"}, {}),
                           ({}, {"project/.npmrc": "npm-version=1.0.0\n"})):
            case = Case(["--version"], files=files, env=env)
            a, b = [run(path, case, command(installation, "main")) for installation in (oracle, app)]
            if a != b or a[0] or a[1] != f"{release}\n".encode():
                raise AssertionError((a, b))
            count += 1
        result = run(path, Case(["help"]), command(app, "main"))
        if result[0] or result[2] or not result[1].endswith(f"npm@{release} {app}\n".encode()):
            raise AssertionError(result)
        count += 1
    return count


def exit_handler(npm, tmp):
    """Exercise process supervision also while the installation is being retired."""
    from check_signals import relay
    app = tmp / "retirable"
    stage(app)
    entry = app / "bin/npm-cli.js"
    for sig in (signal.SIGINT, signal.SIGTERM):
        for code in (0, 23, 127):
            relay(npm, entry, isolated_env, sig, code, "test --silent", direct=True)
    path = tmp / "process"
    for finish, code in (("exit 0",0), ("exit 23",23), ("kill -TERM $$",-signal.SIGTERM)):
        retired = tmp / "retired"
        body = 'mv "$ACTIVE" "$OLD" && echo complete; '+finish
        pkg = json.dumps({"name":"retire-test","scripts":{"test":body}})
        case = Case(["test","--silent"],files={"project/package.json":pkg},
                    env={"ACTIVE":str(app),"OLD":str(retired)})
        result = run(path, case, command(app,"npm-cli.js"))
        if result[:3] != (code, b"complete\n", b"") or app.exists() or not retired.is_dir():
            raise AssertionError(("retirement",code,result))
        retired.rename(app)
    handler = app/"lib/cli/exit-handler.js"
    content = handler.read_bytes()
    pkg = json.dumps({"name":"path-test","scripts":{"test":'printf "%s" "$npm_execpath"'}})
    case = Case(["test","--silent"],files={"project/package.json":pkg})
    for change in ("intact", "changed", "missing", "linked"):
        if change == "changed":
            handler.write_bytes(content+b"\n// replaced\n")
        if change == "missing":
            handler.unlink()
        if change == "linked":
            handler.symlink_to(ROOT/"lib/cli/exit-handler.js")
        native = app / "bin/vnpm"
        expected = entry if change == "intact" else native
        result = run(path, case, [native])
        if result[:3] != (0,os.fsencode(expected),b""):
            raise AssertionError(("npm_execpath",change,result))
    print("Exit handler: 6 forwarded signals, 3 retired installs and 4 script entry checks passed.")


def check_launchers(npm):
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        tmp = Path(tmp)
        app = tmp / "安装目录 'with space'" / "node_modules" / "vnpm"
        stage(app)
        global_links(app)
        count = 0
        raw = BIN.parent / "launcher-raw"
        raw.mkdir(exist_ok=True)
        raw = Path(tempfile.mkdtemp(dir=raw, prefix="prefix-"))
        failed = 0
        for root in (ROOT, app):
            removed_api(npm, root)
            count += 1 + prefixes(npm, root)
            failed += prefix_failures(npm, root, raw / ("source" if root == ROOT else "staged"))
            count += check_entries(npm, root, source=root == ROOT)
        print(f"Launchers: {failed} prefix failures checked with separate Node stacks. Raw output in {raw}.")
        count += relative_entries(npm, app, tmp)
        count += shell_layout(npm, app, tmp)
        shell_conversion(npm, tmp)
        platform_dispatch(npm, app, tmp)
        count += versioned(tmp)
        node_gyp(tmp)
        safety = check_selection(app, tmp)
        check_precedence(app, tmp)
        failures(tmp)
        exit_handler(npm,tmp)
        print(f"Launchers: {count} CLI and module cases match. {safety} prefix selections "
              "and 2 missing-binary checks passed. Verified paired shims and node-gyp dispatch.")


if __name__ == "__main__":
    subprocess.run(["lake", "build", "vnpm", "vnpx", "vnpm-prefix"], cwd=ROOT, check=True)
    with tempfile.TemporaryDirectory(prefix="vnpm-launchers-") as temp:
        npm = Path(temp) / "npm"
        export_reference(npm)
        check_launchers(npm)
