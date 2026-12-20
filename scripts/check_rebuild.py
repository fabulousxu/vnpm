"""test/lib/commands/rebuild.js filters and workspaces/arborist/.../rebuild.js."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product

from check_bin_links import DOS, executable
from check_cli import Case, worker_count
from check_install_cli import sample
from check_ls import files
from offline_pair import pair


def projects():
    app, *_ = sample()
    for nested, bundle in [(False, False), (True, False), (True, True)]:
        p = executable()
        if nested:
            p["dependencies"] = {"@x/q":"^2.0.0"}
        if bundle:
            p["bundleDependencies"] = ["@x/q"]
        q = {**executable("@x/q", "q"), "version":"2.4.1"}
        location = ("node_modules/p/" if nested else "") + "node_modules/@x/q"
        yield {**files({"":app,"node_modules/p":p,location:q}),
               "project/node_modules/p/bin/run.js":DOS, "project/"+location+"/q":DOS}, {}
    yield {**files({"":{**app,"workspaces":["work/*"]},"work/p":executable()}),
           "project/work/p/bin/run.js":DOS}, {"project/node_modules/p":"../work/p"}


def cases():
    for (data,links), spec in product(projects(), [
            "", "p", "p@*", "p@1", "p --no-rebuild-bundle", "p@1.0.0", "p@^2", "'p@>=1.0 <2'", "@x/q", "@x/q@~2.4",
            "p @x/q", "bogus", "./node_modules/p", "./work/p", "./node_modules/@x/q",
            "./node_modules/p/node_modules/@x/q", "foo@file:./node_modules/p", "p@latest", "p@npm:q",
            "file:p.tgz", "https://invalid.example/p.tgz", "@bad@", "--dry-run", "--silent", "--no-bin-links",
            "--no-workspaces", "--workspaces", "-w p", "--package-lock-only", "--allow-scripts=p"]):
        yield Case("rebuild --json --ignore-scripts "+spec, files=data, links=links)
    for args in ["", "p", "p@^1", "--global", "foo@tag", "--no-bin-links", "--ignore-scripts",
                 "--workspaces", "-w p", "--no-workspaces"]:
        yield Case("rb "+args)
    for data, links in projects():
        for cmd in ["rebuild", "rb --no-bin-links", "rebuild p", "rebuild p@tag", "rebuild --no-workspaces"]:
            yield Case(cmd, files=data, links=links)


def check_rebuild(npm, binary, isolated_env):
    items = list(cases())

    def compare(item):
        i,c = item
        a,b = pair(npm,binary,isolated_env,c,"rebuild-"+str(i))
        if a != b:
            raise AssertionError((i,c,a,b))

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(items)))
    print(f"Rebuild: {len(items)} CLI cases match (exit, streams, files, modes and links).")
