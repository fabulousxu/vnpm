"""Exercise @npmcli/agent selections with independent loopback origin and proxy recorders."""

from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import Case, worker_count
from check_data import check_values
from check_view import packument
from mock_registry import Registry, Reply, run_cli


def check_proxy_rules(npm, env, binary):
    inputs = []
    for host in ["localhost", "a.example.org", "notexample.org", "example.org", "a.b.example.org",
                 "127.0.0.1", "[::1]", "a.example.org."]:
        for scheme in ["http", "https"]:
            for no_proxy in ["", "*", "localhost", "localhost:8888", ".example.org", "example.org",
                             ".EXAMPLE.org", "a.example.org", "org", "org.", "example", "..", "*.example.org",
                             "localhost, .example.org", "127.0.0.1", ".0.0.1", "127.0.0.1:8888", "[::1]"]:
                inputs.append(json.dumps([f"{scheme}://{host}:8888/path", no_proxy]))
    check_values(npm, env, binary, "proxyRules", inputs, """
      const {getProxy} = require('@npmcli/agent/lib/proxy.js')
      console.log(JSON.stringify(inputs.map(x => {
        const [url,noProxy] = JSON.parse(x)
        return !getProxy(url, {proxy:'http://proxy.invalid/',noProxy})
      })))
    """)


def cases():
    for name in ["HTTP_PROXY", "HTTPS_PROXY", "http_proxy", "https_proxy", "PROXY", "Http_Proxy"]:
        yield [], {name: "{P}"}, "p"
        yield [], {name: "{P}", "NO_PROXY": "127.0.0.1"}, "origin"
    for flag in ["--proxy=", "--https-proxy="]:
        yield [flag + "{P}"], {}, "p"
        yield [flag + "{P}"], {"HTTP_PROXY": "{Q}"}, "p"
        yield [flag + "{P}", "--noproxy=0.0.1"], {}, "origin"
        yield [flag + "{P}", "--noproxy=127.0.0.1,other.test"], {}, "origin"
        yield [flag + "{P}", "--noproxy=a", "--noproxy=127.0.0.1"], {}, "origin"
        yield [flag + "{P}", "--noproxy=*"], {}, "p"
        yield [flag + "{P}", "--noproxy=127.0.0.1:1"], {}, "p"
        yield [flag + "{P}"], {"no_proxy": "127.0.0.1"}, "origin"
        yield [flag + "{P}", "--noproxy=other"], {"no_proxy": "127.0.0.1"}, "p"
        yield [flag + "{AUTH}"], {}, "p"
    yield ["--proxy={Q}", "--https-proxy={P}"], {}, "p"
    yield [], {"HTTPS_PROXY": "{P}", "http_proxy": "{Q}"}, "p"
    yield [], {"proxy": "{Q}", "http_proxy": "{P}"}, "p"
    yield ["--noproxy=127.0.0.1"], {"HTTP_PROXY": "{P}"}, "origin"
    yield ["--noproxy=other"], {"NO_PROXY": "127.0.0.1", "HTTPS_PROXY": "{P}"}, "p"
    yield ["--proxy={P}", "--offline"], {}, None


def check_cli(npm, binary, isolated_env):
    def compare(scenario):
        args, env, expected = scenario

        def serve(*_):
            return Reply(packument())

        with Registry(serve) as origin, Registry(serve) as p, Registry(serve) as q, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
            def expand(s):
                auth = p.url.replace("http://", "http://dummy:t%40st@")
                return s.replace("{P}", p.url).replace("{Q}", q.url).replace("{AUTH}", auth)

            case = Case(["view", "p", "version", *map(expand, args)], env={k: expand(v) for k, v in env.items()})
            # The initial getAgent choice and the socket-level choice are
            # separate in @npmcli/agent. Verify each against its own contract.
            root = Path(tmp) / "work"
            stage = Path(tmp) / "configuration"
            stage.mkdir()
            initial = isolated_env(stage) | case.env
            options = {}
            exclusions = []
            for flag in case.args:
                if flag.startswith("--proxy=") and "proxy" not in options:
                    options["proxy"] = flag.split("=", 1)[1]
                if flag.startswith("--https-proxy="):
                    options["proxy"] = flag.split("=", 1)[1]
                if flag.startswith("--noproxy="):
                    exclusions.append(flag.split("=", 1)[1])
            options["noProxy"] = ",".join(exclusions)
            if expected is not None:
                js = """
                    const {getProxy} = require('@npmcli/agent/lib/proxy.js')
                    const options = JSON.parse(require('fs').readFileSync(0, 'utf8'))
                    const p = getProxy(process.argv[1], options)
                    console.log(p ? p.origin + '/' : 'origin')
                """
                first = subprocess.check_output(["node", "--no-global-search-paths", "-e", js, origin.url],
                                                cwd=npm, env=initial, input=json.dumps(options).encode(), timeout=10)
                if first.decode().strip() != {"origin": "origin", "p": p.url, "q": q.url}[expected]:
                    raise AssertionError((scenario, first))
            direct_env = any(k.lower() == "no_proxy" and v == "127.0.0.1" for k, v in env.items())
            final = "origin" if direct_env else expected
            results = []
            for command in [["node", "--no-global-search-paths", npm / "bin/npm-cli.js"], [binary]]:
                p.requests.clear()
                q.requests.clear()
                observation = run_cli(origin, root, case, command, isolated_env)
                result = observation.result(), list(p.requests), list(q.requests)
                results.append(result)
                counts = [len(r.requests) for r in [origin, p, q]]
                if counts != [int(final == label) for label in ("origin", "p", "q")]:
                    raise AssertionError((command, scenario, counts, observation.stderr))
                if observation.code != int(final is None):
                    raise AssertionError((command, scenario, observation.stderr))
                shutil.rmtree(root)
            if results[0] != results[1]:
                raise AssertionError((scenario, str(results[0])[:950], str(results[1])[:950]))

    items = list(cases())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, items))
    print(f"HTTP proxies: {len(items)} CLI cases match (three loopback endpoints, headers, files and streams).")
