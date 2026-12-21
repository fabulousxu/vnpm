"""Pack committed bins and bundles without executing a lifecycle in the checkout."""

from concurrent.futures import ThreadPoolExecutor

from check_cli import worker_count
from check_git_prepare import compare, run_pair, sample


def cases():
    bins = {"tool/a": "a", "tool/b": "b", "tool/n/x": "one", "tool/n/y": "two",
            "tool/other/x": "three", "tool/.hidden": "hidden", "tool/.dir/secret": "none",
            "tools/another": "sibling", "tool/n/deep/z": "#!/bin/sh\r\necho hello\r\n"}
    folders = [
        {"directories": {"bin": path}} for path in
        ["tool", "./tool/", "tool/n", "missing", "tool/a", "tool/../tools", "tools", "tool/n/deep", "tool:", "tool\\", "./tool//"]
    ] + [{"directories": {"bin": "tool"}, "bin": b} for b in ["tool/a", {"hi":"tool/b"}]]
    for pkg in folders:
        for cmd in ["view URL --json", "view URL bin", "pack URL --json",
                    "i URL --json --no-progress", "i URL --no-bin-links --json --no-progress"]:
            yield sample(cmd + " --ignore-scripts", {}, extra=pkg, files=bins)
    docs = {"node_modules/a/package.json":
                '{"name":"a","version":"1.0.0","dependencies":{"b":"*"},"bin":"exec.js"}',
            "node_modules/a/content":"a", "node_modules/a/exec.js":"code",
            "node_modules/a/.npmrc":"color=always", "node_modules/a/.npmignore":"skip",
            "node_modules/a/skip":"not shipped",
            "node_modules/b/package.json":'{"name":"b","version":"1.1.0"}',
            "node_modules/b/readme":"README", "node_modules/spare/extra":"no"}
    for kind, value in [("bundleDependencies", ["a"]), ("bundledDependencies", ["a"]),
                        ("bundleDependencies", True)]:
        pkg = {"dependencies": {"a": "*"}, kind: value}
        for cmd in ["view URL --json", "pack URL --json", "pack URL --json --dry-run",
                    "i URL --json --no-progress", "i URL --json --no-progress --install-strategy=nested"]:
            for flags in ["", " --ignore-scripts"]:
                yield sample(cmd + flags, {}, extra=pkg, files=docs)
        yield sample("pack URL --ignore-scripts --json", {}, extra=pkg)
        yield sample("pack URL --ignore-scripts --json", {"prepare":"exit 71"}, extra=pkg, files=docs)


def check_git_bins(npm, env, binary, isolated_env):
    def verify(item):
        i, data = item
        return compare(*run_pair(npm, env, binary, isolated_env, (f"tree-{i}", data)))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        counts = list(pool.map(verify, enumerate(cases())))
    print(f"Git bins and bundles: {counts.count(0)} direct matches, {sum(n>0 for n in counts)} "
          "additional full matches after temporary clone cleanup.")
