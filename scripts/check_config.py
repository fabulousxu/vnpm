"""Config commands. Every credential-shaped value below is synthetic and stays offline."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import Case, fixture, snapshot
from reference import reference_command
from test_ports import guard


JS_SPACES = "".join(map(chr, [*range(9, 14), 32, 160, 0x1680, *range(0x2000, 0x200b),
                                 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff]))
SEPARATORS = (*JS_SPACES, JS_SPACES, "\u00a0 \t\ufeff")
GAPS = (*SEPARATORS, "\u200b", "\u180e", "\u0085")


def numeric_cases():
    # npm config get/list/set and config/lib/parse-field.js. Text, JSON, raw
    # spellings on disk and warnings for invalid values are separate oracles.
    for key in ("depth", "fetch-retry-factor"):
        for s in ("9007199254740993", "-9007199254740995", "1000000000000000128",
                  "0x20000000000001", "0.10000000000000001", "0.0000009999999999999999",
                  "1.0000000000000001", "1e-323", "-1e-324", "1e309", "-1e99999",
                  "0e100001", "1e999x", "1.2.3"):
            for args in (["config","get",key], ["config","list","--json"]):
                yield Case([*args, f"--{key}={s}"])
                yield Case(args, env={"npm_config_"+key.replace("-","_"): s})
                yield Case(args, files={"home/.npmrc": f"{key}={s}\n"})
                yield Case(args, files={"project/.npmrc": key+"=${COUNT}\n"}, env={"COUNT":s})
            yield Case(["config","set",f"{key}={s}"])


def date_cases():
    # Exercise raw warnings, Date.toString and JSON through npm config get/list.
    for zone in ("UTC", "America/New_York", "Asia/Kathmandu", "Europe/London"):
        local = {"TZ": zone}
        for s in ("Thu, 01 Jan 1970 00:00:00 GMT", "Jan 1, 1970",
                  "March 10, 2024 2:30", "November 3 2024 01:30",
                  "Mar 31 2024 1:30", "October 27 2024 01:30",
                  "Wed Apr 16 2014 18:30:00 GMT-0700 (Pacific Daylight Time)",
                  "04 Dec 1995 00:12:00.9999 +0545", "Apr 31 2023 12:00 AM UTC",
                  "Jan 1 1970 13:00 PM", "13 Sep 275760 00:01 +0000", "2024-1-1T12:34Z"):
            for args in (["config","get","before"], ["config","list","--json"]):
                yield Case([*args, "--before=" + s], env=local)
                yield Case(args, env={**local, "npm_config_before":s})
                yield Case(args, files={"home/.npmrc": "before=" + s + "\n"}, env=local)
                yield Case(args, files={"project/.npmrc": "before=${DATE}\n"}, env={**local, "DATE":s})


def url_cases():
    # test/lib/commands/config.js plus nopt/lib/type-defs.js validateUrl.
    # These cases inspect config values and npmrc bytes without using a URL.
    for key in ("registry", "proxy", "https-proxy", "init-author-url", "init.author.url"):
        for s in ("HTTPS://EXAMPLE.INVALID:00443/a/./b/../c", "https://test.invalid?q=汉 字#ok",
                  "https://example.invalid/a b", "https://a.invalid/%2e/%2E./next",
                  "https://bücher.invalid/straße", "https://例子.测试/包",
                  "http://[2001:0db8:0:0:0:0:0:1]:08080/q", "https://a.invalid:65536",
                  "https://bad host.invalid/", "http://192.0.2.1:00080",
                  "ws://HOST.invalid:80", "file:///C|/docs/../../readme",
                  "file://localhost/tmp/目录", "git+https://HOST.invalid/a/../b",
                  "mailto:名 字@example.invalid?subject=js 4", "custom:folder a?query=two words"):
            for args in (["config", "get", key], ["config", "list", "--json"]):
                yield Case([*args, "--" + key + "=" + s])
                yield Case(args, env={"npm_config_" + key.replace("-", "_"): s})
                yield Case(args, files={"home/.npmrc": key + "=" + s + "\n"})
                yield Case(args, files={"project/.npmrc": key + "=${ADDRESS}\n"}, env={"ADDRESS":s})
            yield Case(["config", "set", key+"="+s])


def mask_cases():
    # config/lib/parse-field.js parses text before nopt.clean for env and files.
    # The CLI validates text before converting it to the numeric field.
    for value in ("0", "00", "08", "09", "018", "0o", "0o0", "0o7", "0o17", "0o777",
                  "0o1000", "0O77", "0x1", "012", "0008", "0777", "01000", "255", "511",
                  "512", "777", "1234", "-1", "3.5", "x", "0022"):
        for args in (["get", "umask"], ["config", "list", "--json"]):
            yield Case([*args, "--umask=" + value])
            yield Case(args, env={"npm_config_umask": value})
            yield Case(args, files={"home/.npmrc": "umask=" + value + "\n"})
            yield Case(args, files={"project/.npmrc": "umask=${MASK}\n"}, env={"MASK": value})

    # parseInt rounds after reading the entire radix-specific spelling.
    # Keep successful lookup, warning text, JSON and file writes separate.
    for value in ("01", "0o01", "0o777", "0o1000", "511", "512", "9007199254740991", "9007199254740993",
                  "9007199254740995", "1000000000000000128", "1" + "0" * 21, "1" + "0" * 405,
                  "0o" + "7" * 24, "0" + "7" * 405, "00" + "7" * 18 + "1",
                  "0O17", "3.6", "false", "\t010", "${MASK}", " 0o20 ",
                  "0o" + "7" * 405 + "8", "1" + "0" * 400 + "x"):
        env = {"MASK": "07"}
        for args in (["get", "umask"], ["config", "list", "--json"]):
            yield Case([*args, "--umask=" + value], env=env)
            yield Case(args, files={"home/.npmrc": "umask=" + value + "\n"}, env=env)
            yield Case(args, env={**env, "npm_config_umask": value})
        yield Case(["config", "set", "umask=" + value], env=env)


def trimmed_writes():
    # npm/lib/commands/config.js keyValues trims both sides of '=' and
    # the two-argument form with String.trim. Keep internal text verbatim.
    for gap in GAPS:
        key = gap + "tag" + gap
        value = gap + "beta=2" + gap
        for args in ([key + "=" + value], [key, value],
                     ["tag=alpha", key + "=" + gap + "beta", "tag=omega"],
                     ["tag=" + gap], ["tag", gap], ["umask=00" + gap],
                     ["message=" + gap + "left" + gap + "right" + gap]):
            yield Case(["config", "set", *args],
                       files={"home/.npmrc": "tag=before\nmessage=old\n"})
    for args in (["\u2003tag\u3000", "x=y=z"], ["\u00a0tag\ufeff"],
                 ["tag=x", "\u00a0tag ", " final\u202f"], ["\u00a0", "x"],
                 ["\u3000=\u3000"], ["message=  a= b=c==\u3000"],
                 ["tag=\u180einner\u200b\u3000", "message=\ufeffm=1"],
                 ["umask=00\u2003"]):
        yield Case(["config", "set", *args])


def option_cases():
    for value in ("2019-03-14T12:34:56.0999+03:00", "2024-02-29", "2022-04-30T23:59:59.900Z",
                  "1969-12-31T23:59:59.999Z", "null", "not-a-date"):
        for tz in (None, "UTC", "Asia/Shanghai", "America/New_York"):
            for cmd in ("config get before", "get before tag before", "config list", "config list --json"):
                yield Case(cmd + " --before=" + value, env={"TZ": tz})
    for key in ("ca", "cidr", "orgs", "packages", "scopes", "include", "omit", "replace-registry-host"):
        for value in ("null", "false", "true", "invalid", "dev"):
            for cmd in ("config get " + key, "config list", "config list --json"):
                yield Case(cmd + " --" + key + "=" + value,
                           files={"home/.npmrc": "omit[]=dev\ninclude[]=optional\n"})
    for value in ("127.0.0.1", "::1", "invalid-address", "null"):
        for cmd in ("config get local-address", "config list", "config list --json", "prefix"):
            yield Case(cmd + " --local-address=" + value)
            yield Case(cmd, env={"npm_config_local_address": value})


def read_cases(npm, env):
    keys = json.loads(subprocess.check_output([
        "node", "--no-global-search-paths", "-e",
        "console.log(JSON.stringify(Object.keys(require('@npmcli/config/lib/definitions').defaults)))",
    ], cwd=npm, env=env, timeout=30))
    # config.js "config get single key", "config get multiple keys", "config list --long".
    public = [k for k in keys if k not in ("_auth", "password")]
    cases = [Case(["config", "get", *public, "npm-version", "unknown"]), *option_cases()]
    cases += [Case("config get browser " + flag) for flag in (
        "--browser", "--no-browser", "--browser=false", "--browser=xdg-open",
        "--browser=/example", "--browser=0", "--no-browser --json",
        "--no-browser --offline", "--json --no-browser", "--browser=null")]
    cases += [Case("config get browser", env={"npm_config_browser": value})
              for value in ("xdg-open", "false", "0", "/example")]
    cases += [Case(args) for args in [
        "get", "config", "config wrong", "config get", "config get --json", "config list",
        "config ls --long", "config list --json", "config list --json -g", "config get registry",
        "get registry tag", "c get missing", "get unknown --json", "get registry --json",
        "config get cache-max umask browser color workspace", "config get global location --global",
        "config get prefix location global --location=global", "config get globalconfig --globalconfig xx",
        "config get prefix globalconfig global-ignore-file -C ./test", "config list --scope hello",
        "config get scope --scope name", "config get scope --scope @name",
        "config get diff --diff=one --diff=two", "get global --no-global", "get registry --bad",
        "config get registry --bad", "config list --no-color -l --scope foo --tag next",
        "config set", "config delete", "config del", "config rm", "config get workspace -w foo",
    ]]
    for key in ["_auth", "_password", "_authToken", "_foo", "username", "auth", "authToken",
                "email", "password", "keyfile", "//localhost/:_authToken", "//localhost/:certfile",
                "//host/:_secret", "//a.example:password"]:
        cases.append(Case(["config", "get", "registry", key, "--json"]))
    # config.js "config redacted values", "config list with publishConfig" and proxy environment.
    values = {
        "project/.npmrc": "registry=https://project.example/\n//reg.example/:_authToken=dummy\n",
        "home/.npmrc": "registry=https://user.example/\nfetch-retries=5\nnoproxy[]=a\nnoproxy[]=b\n",
        "prefix/npmrc": "tag=custom\nregistry=https://system.example/\n",
        "project/package.json": '{"publishConfig":{"access":"public","registry":"https://test/"}}',
    }
    for args in ["config get registry tag fetch-retries noproxy", "config list", "config list -g",
                 "config ls -l", "config list --json", "config list --json --tag x --registry=https://cli/"]:
        cases.append(Case(args, files=values))
    for text in ["https://alice:dummy@example.test/", "npm_" + "x" * 36,
                 "abcdef12-1234-1234-1234-123456789abc"]:
        for args in ["config get tag", "config ls", "config list --json"]:
            cases.append(Case(args, files={"home/.npmrc": "tag=" + text + "\n"}))
    for args in ["config list -l", "config list --json", "get editor shell color unicode omit"]:
        cases.append(Case(args, env={"EDITOR": "joe", "VISUAL": "vi", "SHELL": "/bin/bash",
                                     "NO_COLOR": "1", "LANG": "en_US.UTF-8", "NODE_ENV": "production"}))
    cases += [
        Case("config list", env={"HTTPS_PROXY": "http://proxy.invalid", "no_proxy": "localhost"}),
        Case("config list --json", files={"home/.npmrc": "extra=true\n//registry/:email=example\n"}),
        Case("config list", files={"home/.npmrc": "extra=true\n//registry/:email=example\n"}),
        Case("config get registry tag", env={"npm_config_tag": "next"}),
        Case("config get userconfig globalconfig", env={"npm_config_globalconfig": None}),
    ]
    for url in ["https://EXAMPLE.ORG:443", "invalid", "https://alice:dummy@host/"]:
        for args in ["config get registry", "get registry", "root --json"]:
            for ending in ["\n", "\\n"]:
                cases.append(Case(args, files={"home/.npmrc": "registry=" + url + ending}))
        cases.append(Case(["config", "get", "registry", "--registry=" + url]))
    return cases


def config_history(cli, root, initial, actions, isolated_env):
    cwd, env = fixture(initial, root, isolated_env)
    steps = []
    markers = (b"dummy-proxy", b"dummy-scope", b"dummy-publish", b"dummy-user", b"dummy-other")

    def run(*args, stdout=None, protected=None):
        p = subprocess.run(guard([], [*cli, *args]), cwd=cwd, env=env,
                           stdin=subprocess.DEVNULL, capture_output=True, timeout=40)
        state = snapshot(root)
        if p.returncode != int(protected is not None) or (stdout is not None and p.stdout != stdout):
            raise AssertionError((args, p.returncode, p.stdout, p.stderr))
        if protected and f"The {protected} option is protected".encode() not in p.stderr:
            raise AssertionError((args, p.stderr))
        if any(marker in p.stdout or marker in p.stderr for marker in markers):
            raise AssertionError(("unexpected private config in output", args))
        steps.append((args, p.returncode, p.stdout, p.stderr, state))
        return p.stdout, p.stderr, state.get("home/.npmrc")

    actions(run)
    return steps


def check_config_sequences(npm, binary, isolated_env):
    """Replay test/lib/commands/{config,get,set}.js across persistent npmrc edits."""
    def replay(initial, actions):
        # Each CLI keeps its own HOME across steps, at the same absolute path.
        with tempfile.TemporaryDirectory(dir=npm.parent) as td:
            root = Path(td) / "fixture"
            root.mkdir()
            expected = config_history(reference_command(npm, []), root, initial, actions, isolated_env)
            shutil.rmtree(root)
            root.mkdir()
            actual = config_history([binary], root, initial, actions, isolated_env)
            for a, b in zip(expected, actual, strict=True):
                if a != b:
                    raise AssertionError((actions.__name__, a, b))
            return len(expected)

    def edits(run):
        # "config set key" deletes the last user value, including the file.
        run("config", "get", "access", stdout=b"public\n")
        _, _, saved = run("config", "set", "access", stdout=b"")
        if saved is not None:
            raise AssertionError(("empty user config not removed", saved))
        run("config", "get", "access", stdout=b"null\n")

        # "config get private key" and "config redacted values". Do not rely
        # on matching errors alone: check both masked text and JSON omission.
        scoped = "//localhost:8080/:_password"
        for key in ("_authToken", "authToken", scoped):
            run("config", "get", key, protected=key, stdout=b"")
        run("config", "set", "proxy", "https://proxy.invalid/", stdout=b"")
        run("config", "get", "proxy", stdout=b"https://proxy.invalid/\n")
        run("config", "set", "proxy", "https://u:dummy-proxy@proxy.invalid/", stdout=b"")
        run("config", "get", "proxy", protected="proxy", stdout=b"")
        run("config", "get", "all", "proxy", "--json", protected="proxy")
        run("config", "set", scoped + "=dummy-scope", stdout=b"")
        run("config", "get", scoped, protected=scoped, stdout=b"")
        out, _, _ = run("config", "ls")
        if (b'proxy = "https://u:***@proxy.invalid/"' not in out.splitlines() or
                (scoped + " = (protected)").encode() not in out.splitlines()):
            raise AssertionError(("config ls", out))
        data = json.loads(run("config", "list", "--json")[0])
        if "proxy" in data or scoped in data:
            raise AssertionError(("private fields in JSON", data))

    def aliases(run):
        # set.js "test-config-item" and get.js "should retrieve values from config".
        run("get", "tag", "fund", stdout=b"tag=beta\nfund=true\n")
        _, _, saved = run("set", "fund=true", stdout=b"")
        if saved != ("file", 0o600, b"tag=beta\nfund=true\n"):
            raise AssertionError(("set fund", saved))
        run("get", "tag", "fund", stdout=b"tag=beta\nfund=true\n")
        run("get", "editor", "--editor=vigor", stdout=b"vigor\n")

    proxies = {"HTTP_PROXY": "http://proxy.invalid:8080", "HTTPS_PROXY": "https://secure.invalid:8443",
               "NO_PROXY": "localhost,127.0.0.1"}
    publish = {"registry": "https://some.invalid", "other": "not defined",
               "//some.invalid:_authToken": "dummy-publish"}

    def listing(run):
        # "config list with proxy environment variables" and both branches
        # of "config list with publishConfig". No registration or publishing.
        local, warnings, _ = run("config", "list")
        lines = [b"; environment-related config", b'registry = "https://some.invalid"',
                 b"//some.invalid:_authToken = (protected)"]
        lines.extend(f'; {key} = "{value}"'.encode() for key, value in proxies.items())
        if not set(lines).issubset(local.splitlines()) or b'Unknown publishConfig config "other"' not in warnings:
            raise AssertionError(("local config", local, warnings))
        global_out, warnings, _ = run("config", "list", "--global")
        if b"publishConfig" in global_out or b"some.invalid" in global_out or warnings:
            raise AssertionError(("global config", global_out, warnings))

    def layers(run):
        # "config get no args" should be identical to "config list".
        short, _, _ = run("config", "list")
        run("config", "get", stdout=short)
        long, _, _ = run("config", "list", "--long")
        data = json.loads(run("config", "list", "--json")[0])
        for key, value in (("tag", "from-project"), ("init-license", "from-global"),
                           ("init-author-name", "from-user")):
            line = f'{key} = "{value}"'.encode()
            if line not in short.splitlines() or line not in long.splitlines() or data.get(key) != value:
                raise AssertionError(("missing layered config", key, short, long, data))
        run("config", "get", "all", stdout=b"false\n")
        run("config", "get", "yes", "all", stdout=b"yes=null\nall=false\n")

    def multiple(run):
        # "config delete multiple keys" and "config set key1 value1 key2=value2 key3".
        _, _, saved = run("config", "delete", "access", "all", stdout=b"")
        if saved != ("file", 0o600, b"audit=false\n"):
            raise AssertionError(("delete access all", saved))
        run("config", "get", "access", "all", "audit", stdout=b"access=null\nall=false\naudit=false\n")
        run("config", "set", "access", "public", "all=true", "audit=true", stdout=b"")
        _, _, saved = run("config", "set", "access", "restricted", "all=false", "audit", stdout=b"")
        if saved != ("file", 0o600, b"access=restricted\nall=false\n"):
            raise AssertionError(("mixed assignments", saved))
        run("config", "get", "access", "all", "audit", stdout=b"access=restricted\nall=false\naudit=true\n")
        run("config", "set", "@npm:registry", "https://registry.invalid", stdout=b"")
        run("config", "get", "@npm:registry", stdout=b"https://registry.invalid\n")
        _, warnings, _ = run("config", "set", "access=foo", stdout=b"")
        if b'invalid config access="foo" set in' not in warnings:
            raise AssertionError(("invalid access", warnings))

    def global_edits(run):
        # "config delete key" / "config set key=value" with both global flags.
        for flag in ("--location=global", "--global"):
            run("config", "delete", "access", flag, stdout=b"")
            run("config", "get", "access", "all", stdout=b"access=null\nall=true\n")
            run("config", "set", "access=restricted", flag, stdout=b"")
            run("config", "get", "access", "all", stdout=b"access=restricted\nall=true\n")

    project = {"project/.npmrc": "tag=value", "project/package.json": json.dumps({"publishConfig": publish})}
    config = {"project/.npmrc": "tag=from-project", "prefix/npmrc": "init-license=from-global",
              "home/.npmrc": "init-author-name=from-user\n_auth=dummy-user\n//nerfdart:_auth=dummy-other"}
    count = replay(Case([], files={"home/.npmrc": "access=public"}), edits)
    count += replay(Case([], files={"home/.npmrc": "tag=beta"}), aliases)
    count += replay(Case([], files=project, env=proxies), listing)
    count += replay(Case([], files=config), layers)
    count += replay(Case([], files={"home/.npmrc": "access=public\nall=true\naudit=false"}), multiple)
    count += replay(Case([], files={"prefix/npmrc": "access=public\nall=true"}), global_edits)
    if count != 43:
        raise AssertionError(("config sequence coverage", count))
    print(f"Config sequences: {count} paired steps match (exit, streams, files and permissions).")


def ordered_config_cases():
    # lib/commands/config.js edit, list and publishConfig all use English
    # collation. Include duplicates after Unicode normalization and case ties.
    groups = [
        ["a","A","aa","Aa","aA","Z","z","a_x","a-y","a.y","a/y","a@y","a0"],
        ["test","test2","test10","test.1","Test","TEST","test-flag","test_flag","test/flag"],
        ["a!","a_","a$","a%","a*","a@","a+","a.","a?","a-","a:","a/","a|","a&"],
        ["x","X","xé","xe\u0301","xÄ","xÀ","x中","x🐳","xø","xß","xss","XK"],
        ["中文","全局","保存","压缩","版本","包","依赖","测试","路径","abc"],
        ["Å","A\u030a","a\u030a","å","𝕒","a","ä","Ä","ŏ","🍐","δ","😄"],
        ["👥","🧑","🥗","Á","a","A","z","Ç","ç","zö","ZÉ","ô"],
        ["1","12","001","02","2","3","4294967294","4294967295","a","z"],
        ["@scope:registry","@Scope:registry","@team:registry","@a:registry","@A:registry"],
        ["@中:registry","@A:registry","@ä:registry","@x:registry","@Ω:registry"],
        ["tag","tag-version-prefix","access","message","description","save","save-prefix"],
    ]
    for keys in groups:
        for order in (keys, list(reversed(keys))):
            values = {key: ("https://example.test/" if key.endswith(":registry")
                            else "true" if key in ("description", "save")
                            else "public" if key == "access" else f"k{i}")
                      for i, key in enumerate(order)}
            data = "".join(f"{key}={value}\n" for key, value in values.items())
            manifest = json.dumps({"name": "project", "version": "1.0.0", "publishConfig": values})
            for args in ("config list", "config list -l", "config list --json",
                         "config edit --editor=/bin/true"):
                yield Case(args, files={"home/.npmrc": data})
            for args in ("config list", "config list -l", "config list --json"):
                yield Case(args, files={"project/package.json": manifest})
            yield Case("config list", files={"home/.npmrc": data, "project/.npmrc": data,
                                              "project/package.json": manifest})

    # Queued warnings use the final segment even for an empty suffix.
    # File and CLI diagnostics use the complete name in the latter case.
    for key in ("a:", "a:b:", "a:x", "@s:x", "a:tag", "a:b:tag", "x", "中文", ""):
        manifest = json.dumps({"name": "project", "version": "1.0.0",
                               "publishConfig": {key: "test", "tag": "next"}})
        for flags in ("", " --color=always", " --silent", " -l", " --json", " --global"):
            yield Case("config list" + flags, files={"project/package.json": manifest})
        if key:
            for flags in ("", " --color=always", " --strict-npmrc"):
                yield Case("config list" + flags, env={"npm_config_" + key: "demo"})
                yield Case("config list" + flags, files={"home/.npmrc": key + "=dummy\n"})
    for key in ("noproxy", "ca", "cidr", "user-agent", "message", "tag"):
        for suffix in ("\n", "\r\n"):
            data = "".join(f"{key}[]={x}{suffix}" for x in
                           ["汉字", "a-", "e\u0301", "É", "é", "Z", "0", "😀"])
            yield Case("config edit --editor=/bin/true", files={"home/.npmrc": data})


def agent_input_cases():
    # workspaces/config/lib/definitions/definitions.js flattens user-agent
    # before commands run, even if a later layer could override its value.
    for data in ("user-agent[]=test\n", "user-agent[]=a\nuser-agent[]=b\n", "user-agent[]=\n",
                 "user-agent[]=null\n", "user-agent[]=true\n", "user-agent[]=3.5\n",
                 "user-agent=false\n", "user-agent=null\n", "user-agent=true\n", "user-agent=7\n",
                 "user-agent=\n", "user-agent=undefined\n", "user-agent='null'\n",
                 "[user-agent]\nkey=txt\n", "user-agent=custom/{node-version}\n", "[user-agent]\n"):
        for name in ("home/.npmrc","project/.npmrc","prefix/npmrc"):
            for cmd in ("--version", "root", "root --json", "config list --json",
                        "config edit --editor=/bin/true", "root --json --user-agent=override"):
                yield Case(cmd, files={name: data})
    for value in ("", "true", "false", "null", "undefined", "3", "smoke/{arch}", "  "):
        for args in (["get", "user-agent"], ["root", "--json"], ["--version"]):
            yield Case([*args, "--user-agent=" + value])
            yield Case(args, env={"npm_config_user_agent": value})
    for agent in ("user-agent=null\n", "user-agent[]=test\n", "user-agent=ok\n"):
        for other in ("omit=true\n", "include=true\n", "production=true\nomit=true\n",
                      "workspace[]=p\nomit=true\n", "workspaces=false\ninclude=true\n"):
            for data in (agent + other, other + agent):
                yield Case("root --json", files={"home/.npmrc": data})
            for first, second in ((agent, other), (other, agent)):
                yield Case("root --json", files={"home/.npmrc": first, "project/.npmrc": second})
    for value in ("--no-user-agent", "--user-agent", "--user-agent=false",
                  "--user-agent=foo --user-agent=bar", "--user-agent true"):
        yield Case("root --json " + value)
        yield Case("config list --json " + value)
    for file in ("home/.npmrc", "project/.npmrc"):
        for key in ("user-agent[]", "user-agent"):
            for value in ("null", "true", "false"):
                for cmd in ("config set tag=next", "root --json --silent", "root --json --color=always"):
                    yield Case(cmd, files={file: key + "=" + value + "\n"})


def write_cases():
    # config.js "config set key1 value1 key2=value2 key3", scoped, nerf-darted
    # and deprecated options. Compare actual raw bytes and permissions on disk.
    files = {"home/.npmrc": "access=public\nall=true\naudit=true\n",
             "prefix/npmrc": "access=private\nall=true\n",
             "project/.npmrc": "access=restricted\nall=false\n"}
    cases = [Case(args, files=files) for args in [
        "set", "set access=private", "config set access restricted", "config set access=restricted",
        "config set access restricted all=false audit", "config set access", "config set access=",
        "config set access=bad", "config set tag=x tag=y", "config set scope=foo",
        "config set tag=x -g", "set tag=x --global", "config set access=public --location=global",
        "config set access=private --location=project", "set tag=x --location=user -g",
        "config set tag=x --location=project -g", "config set @npm:registry=https://test.example",
        "config set //npm.example/:_authToken=dummy", "config set registry=https://EXAMPLE.ORG",
        "config set access=public nonexistent=something", "config set unknown=bad --json",
        "config set production=true", "config set only=dev", "config set tag=new production=true",
        "config set access=bad tag=t", "config set access=bad registry=bad",
        "config delete access", "config rm access all", "config del access all audit",
        "config delete missing", "config delete access --location=project",
        "config delete access --global", "config delete access --location=global",
        "config delete access --location=user", "config set tag=t --userconfig=./new/file",
    ]]
    for key in ["location", "loglevel", "install-strategy", "auth-type", "fetch-retries",
                "lockfile-version", "allow-git", "omit", "include", "audit-level", "registry",
                "proxy", "sbom-format", "umask"]:
        cases.append(Case(["config", "set", key + "=bad"]))
    for value in ["a=b=c", "abc#123", ";start", "[abc]", "é 中文", "'abc'", "a\nb", "${HOME}"]:
        cases.append(Case(["config", "set", " tag ", "  " + value + "  "]))
    for raw in ["#comment\r\nuser-agent=${HOME}\r\n; deep\r\nregistry=https://test/\r\n",
                "noproxy[]=a\nnoproxy[]=b\n", "tag=old\n[dev]\nx=3\n[prod]\ny=false\n",
                "audit\ncolor=true\naccess=null\n", "tag=x\ntag=y\n"]:
        cases.append(Case("config set tag=fresh", files={"home/.npmrc": raw}))
    cases.extend([
        Case("config set save-dev=true save-prod=true"),
        Case("config delete missing"),
        Case("config delete missing", files={"home/.npmrc": "; comments\n"}),
        Case("config set tag=next", files={"home/target": "all=true\n"},
             links={"home/.npmrc": "target"}),
        Case("config delete all", files={"home/target": "all=true\n"},
             links={"home/.npmrc": "target"}),
    ])
    return cases


def auth_cases():
    # test/lib/commands/config.js "repairs all configs by default" and "repairs
    # only the config specified by --location if asked".
    files = {"prefix/npmrc": "_authtoken=notatoken\n_authToken=afaketoken",
             "home/.npmrc": "_authtoken=notatoken\n_auth=beef",
             "project/.npmrc": "email=user@example.test\nusername=ignored\n"}
    cases = [Case("config fix"), Case("config fix", files={"home/.npmrc": "# keep me\ntag=next\n"})]
    cases.extend(Case(args, files=files) for args in [
        "config fix", "config fix --location=user", "config fix --location=project",
        "config fix --location=global", "config fix -g", "config fix --json", "root",
        "root --json", "root -h", "get registry", "config get registry", "config get _auth",
        "--version", "root --registry=https://user:dummy@EXAMPLE:443/a/b?ref=x",
    ])
    for text in [
            "_authtoken=dummy\n-authtoken=also-dummy\n", "_auth=abc\n", "_authToken=dummy\n",
            "username=alice\n_password=fake\n", "username=bob\n", "_password=missing\n",
            "email=alice@example.test\n", "certfile=a\nkeyfile=b\n", "keyfile=b\n", "certfile=a\n",
            "_auth=abc\n//registry.npmjs.org/:_auth=keep\n",
            "_authToken=${FAKE_TEST_VARIABLE}\n", "registry=https://EXAMPLE.ORG:443/r/\n_auth=abc\n",
            "registry=http://localhost:8080/releases/test\n_authToken=abc\n",
            "registry=invalid\nusername=alice\n", "//registry.example/:_authToken=abc\n"]:
        for cmd in ["config fix", "prefix --json"]:
            cases.append(Case(cmd, files={"home/.npmrc": text},
                              env={"FAKE_TEST_VARIABLE": "dummy-unexpanded"}))
    for files in [
            {"home/.npmrc": "_auth=a\n", "prefix/npmrc": "_auth=b\n"},
            {"home/.npmrc": "_auth=a\n", "project/.npmrc": "//registry.npmjs.org/:_auth=b\n"},
            {"home/.npmrc": "username=alice\n", "prefix/npmrc": "_password=fake\n"}]:
        cases.extend(Case(args, files=files) for args in ["config fix", "config fix --location=project"])
    return cases


def editor_cases():
    # config.js "config edit", "config edit - editor exits non-0".
    editor = """#!/bin/sh
printf '%s\\n' "$@" > "$HOME/args"
printf '%s\\n' "editing"
printf '%s\\n' "editor diagnostic" >&2
exit "$1"
"""
    cases = []
    for args, code, data in [
            ("", 0, {}), ("--json", 1, {}), ("--global", 0, {}),
            ("--location=project", 0, {}), ("--location=user", 0, {"home/.npmrc": "; notes\n"}),
            ("", 0, {"home/.npmrc": "tag=beta\nall=false\n;comment\nregistry=https://example.test\n"}),
            ("", 3, {"home/.npmrc": "all=true\n"}),
            ("", 0, {"home/.npmrc": "foo=bar\nbar=baz"}),
            ("--location=project", 0, {"project/.npmrc": "tag=t\naccess=public\n"}),
            ("--location=global", 0, {"prefix/npmrc": "tag=t\naccess=public\n"}),
            ("", 0, {"home/.npmrc": "noproxy[]=a\nnoproxy[]=z\n_auth=dummy\n"}),
            ("--userconfig './custom config'", 0, {"project/custom config": "color=true\n"})]:
        cases.append(Case("config edit " + args, files={**data, "editor": editor},
                          executable=("editor",), env={"EDITOR": "{BASE}/editor " + str(code) + " --test"}))
    cases.append(Case("config edit --editor='/bin/true'", env={
        "EDITOR": "/bin/false", "SHELL": "/bin/bash", "NODE_ENV": "production",
        "LC_ALL": "en_US.UTF-8", "NO_COLOR": "1"}))
    return cases


def editor_words():
    # config.js edit and edit.js spawn share split(/\s+/). The fixed local
    # program reports argv with NUL separators, including any trailing field.
    for gap in GAPS:
        suffixes = [" --wait" + gap + gap + "file", " --wait" + gap,
                    " --arg=" + gap + "x" + gap + "y", " " + gap + " --two"]
        if gap in SEPARATORS:
            suffixes.extend([gap + "--first", gap + "'a b'" + gap + r"c\d"])
        for suffix in suffixes:
            for cmd, code in [(["config", "edit"], 0), (["edit", "p", "--ignore-scripts"], 5)]:
                editor = "#!/bin/sh\nprintf '%s\\0' \"$@\" > \"$HOME/args\"\nexit " + str(code) + "\n"
                files = {"editor": editor, "home/.npmrc": "tag=beta\ncolor=false\n"}
                if cmd[0] == "edit":
                    files["project/node_modules/p/package.json"] = '{"name":"p","version":"1.0.0"}'
                yield Case(cmd, files=files, executable=("editor",),
                           env={"EDITOR": "{BASE}/editor" + suffix})


def validation_cases(npm, env):
    # workspaces/config/lib/index.js #loadObject, validate and invalidHandler.
    definitions = json.loads(subprocess.check_output([
        "node", "--no-global-search-paths", "-e", """
        const defs = Object.entries(require('@npmcli/config/lib/definitions').definitions)
        const domains = defs.filter(([key, {type}]) => key !== 'local-address' &&
          Array.isArray(type) && type.every(v => v === Array || v === null ||
          ['string','number'].includes(typeof v))).map(([key]) => key)
        const conflicts = defs.flatMap(([key, d]) => (d.exclusive || []).map(other => [key, other]))
        console.log(JSON.stringify({domains, conflicts}))
        """], cwd=npm, env=env, timeout=30))
    cases = []
    for key in definitions["domains"] + ["fetch-retries", "depth", "umask", "proxy", "https-proxy"]:
        cases.append(Case(["config", "get", key, "--" + key + "=invalid"]))
        cases.append(Case(["get", key], files={"home/.npmrc": key + "=invalid\n"}))
        cases.append(Case(["get", key], env={"npm_config_" + key.replace("-", "_"): "invalid"}))
    for first, second in definitions["conflicts"]:
        def flag(k):
            return "--" + k + {"expect-result-count": "=1", "provenance-file": "=path"}.get(k, "")
        cases.append(Case(["prefix", flag(first), flag(second)]))
        cases.append(Case(["get", first, second, flag(first)],
                          env={"npm_config_" + second.replace("-", "_"): "1"}))
    cases.extend(Case(args) for args in [
        "root --save-dev --save-prod --json", "get save-dev --no-save-dev --save-prod",
        "root --save-prod --save-peer --no-save-prod", "config get access --access=bad --access=public",
        "config get include --include=optional --include=dev --include=none",
        "config get fetch-retries --fetch-retries", "config get depth --depth",
        "config get fetch-retries --fetch-retries=1e3", "config get proxy --proxy=false",
        "get registry --no-registry", "get location --location=bad --silent",
        "get access --access=bad --json", "root --access=bad --loglevel=bad --location=else",
        "root --loglevel=invalid --bad", "root --optional", "root --production",
        "root --dev --only=dev --no-optional", "--version --dev", "root --legacy-bundling",
    ])
    for text in ["access=bad\n", "save-dev=false\nsave-prod=false\n", "omit[]=test\nomit[]=dev\n",
                 "depth=bad\nfetch-retries=invalid\n", "color=abc\nstrict-ssl=abc\n",
                 "key=foo\n", "only=dev\nproduction=true\n"]:
        for cmd in ["get", "config get", "config fix"]:
            cases.append(Case(cmd + " access depth fetch-retries omit color strict-ssl",
                              files={"home/.npmrc": text}))
    cases.extend([
        Case("get registry", files={"prefix/npmrc": "registry=bad\n"}),
        Case("get access", files={"project/.npmrc": "access=oops\n", "home/.npmrc": "access=public\n"}),
        Case("prefix --save-dev", files={"project/.npmrc": "save-prod=true\n"}),
        Case("prefix", files={"home/.npmrc": "save-prod=false\n", "project/.npmrc": "save-dev=true\n"}),
        Case("prefix", env={"npm_config_save_dev": "true", "npm_config_save_peer": "true"}),
        Case("config get loglevel", files={"home/.npmrc": "loglevel=invalid\n"}),
        Case("--version", env={"npm_config_loglevel": "invalid"}),
        Case("config get loglevel --loglevel=notice", files={"home/.npmrc": "loglevel=invalid\n"}),
    ])
    for flags in ["--production", "--no-production", "--dev", "--no-optional", "--optional",
                  "--only=prod", "--omit=dev --include=dev", "--omit=dev --omit=dev",
                  "--include=optional --omit=peer --omit=optional", "--also=dev"]:
        cases.append(Case("config get omit include " + flags))
        cases.append(Case("config list " + flags))
    inherited = {"home/.npmrc": "omit[]=optional\n", "project/.npmrc": "include[]=optional\n"}
    for flags in ["", "--include=dev", "--omit=dev", "--production"]:
        cases.append(Case("config get omit include " + flags, files=inherited))
    for value in ["v1.2.3", "1.2.3+build", "1.2.3-rc.1+test", "bad", "1.0.0-03"]:
        cases.extend([
            Case(["config", "get", "init-version", "--init-version=" + value]),
            Case(["config", "set", "init-version=" + value]),
            Case("get init-version", files={"home/.npmrc": "init-version=" + value + "\n"}),
        ])
    return cases

def typed_writes():
    # config.js "config set key1 value1 key2=value2 key3": validate a
    # typed copy of each entry and compare the bytes written to npmrc.
    from check_options import dates
    keys = ("access audit-level before https-proxy local-address lockfile-version proxy "
            "packages-and-scopes-permission orgs-permission browser logs-dir edit-dir extension-file "
            "save-dev depth expect-result-count expires min-release-age which expect-results "
            "workspaces yes color tag engine-strict ca cidr orgs packages scopes cache").split()
    rows = [Case(["config", "set", k + "=" + value]) for k in keys
            for value in ("null", "false", "0", "invalid", "1")]
    for zone in (None, "UTC", "America/New_York", "Europe/London", "Asia/Shanghai", "Asia/Kathmandu"):
        for (option,) in dates():
            rows.append(Case(["config", "set", option.removeprefix("--")], env={"TZ": zone}))
    for location in ("global", "project", "user"):
        for value in ("0", "13", "12/31/99", "null", "2024-03-10T02:30", "2024-11-03T01:30"):
            rows.append(Case(["config", "set", "tag=next", "before=" + value, "all=true",
                              "--location=" + location], env={"TZ": "America/New_York"}))
    return rows
