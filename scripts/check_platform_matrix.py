"""Check the pinned CI target declarations without running any workflows."""

import argparse
import json
import platform
import re
import subprocess
import sys
from typing import NamedTuple

from reference import BIN, REVISION, ROOT, SOURCE


class Platform(NamedTuple):
    name: str
    os: str
    shell: str


LINUX = Platform("Linux", "ubuntu-latest", "bash")
MAC = Platform("macOS", "macos-latest", "bash")
INTEL = Platform("macOS", "macos-15-intel", "bash")
WINDOWS = Platform("Windows", "windows-latest", "cmd")
PLATFORMS = (LINUX, MAC, INTEL, WINDOWS)
NODES = ("22.22.2", "22.x", "24.15.0", "24.x", "26.0.0", "26.x")
ENGINE = "^22.22.2 || ^24.15.0 || >=26.0.0"
SMOKE = "./scripts/smoke-tests.sh"
PUBLISH = "node ./scripts/publish.js --pack-destination=$RUNNER_TEMP --smoke-publish=true"
SHIMS = "node . test --ignore-scripts -- test/bin/windows-shims.js --no-coverage"
DOC = ROOT / "docs/PLATFORMS.md"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def git(*args):
    return subprocess.check_output(
        ["git", "--no-optional-locks", "-C", SOURCE, *args], text=True, encoding="utf-8")


def sources():
    """Resolve names from Git trees and package manifests, never the working tree."""
    def manifest(path):
        data = json.loads(git("show", f"{REVISION}:{path}package.json"))
        require(data["engines"]["node"] == ENGINE, f"{path}Node engine changed")
        return data

    root = manifest("")
    require(root["name"] == "npm" and root["workspaces"] == [
        "docs", "smoke-tests", "mock-globals", "mock-registry", "workspaces/*"],
        "Review the workspace layout")
    directories = root["workspaces"][:-1] + [
        f"workspaces/{name}" for name in git("ls-tree", "--name-only", REVISION + ":workspaces").splitlines()]
    names = {"ci.yml": "npm", "ci-release.yml": "release"}
    for directory in directories:
        name = manifest(directory + "/")["name"]
        key = "ci-" + name.removeprefix("@").replace("/", "-") + ".yml"
        require(key not in names, f"Duplicate workspace workflow {key}")
        names[key] = name
    actual = set(git("ls-tree", "--name-only", REVISION + ":.github/workflows").splitlines())
    ci = {f for f in actual if f.startswith("ci") and f.endswith((".yaml", ".yml"))}
    require(len(names) == 18 and ci == names.keys(), f"Review the CI workflows {ci ^ names.keys()}")
    return {file: (name, git("show", f"{REVISION}:.github/workflows/{file}"))
            for file, name in names.items()}


def matrix(block, label):
    """Recognize only the generated template-oss schema of this revision."""
    lines = iter(block.splitlines())
    line = next(lines, None)

    def read(prefix):
        nonlocal line
        require(line is not None and line.startswith(prefix), f"{label} expected {prefix!r}, got {line!r}")
        value = line[len(prefix):]
        line = next(lines, None)
        return value

    require(read("        platform:") == "", f"{label} invalid platform list")
    hosts = []
    while line != "        node-version:":
        hosts.append(Platform(read("          - name: "), read("            os: "),
                              read("            shell: ")))
    read("        node-version:")
    versions = []
    while line and line != "        exclude:":
        versions.append(read("          - "))
    removed = []
    if line is not None:
        require(read("        exclude:") == "" and line, f"{label} empty exclusions")
        while line is not None:
            host = re.fullmatch(r"\{ name: (\S+), os: (\S+), shell: (\S+) \}", read("          - platform: "))
            require(host is not None, f"{label} invalid excluded platform")
            removed.append((Platform(*host.groups()), read("            node-version: ")))
    return tuple(hosts), tuple(versions), tuple(removed)


def commands(package):
    if package == "release":
        all_packages = " --ignore-scripts --workspaces --include-workspace-root --if-present"
        return {"lint-all": ("node . run lint" + all_packages, "node . run postlint" + all_packages),
                "test-all": ("node . test" + all_packages,), "smoke-tests": (SMOKE,),
                "publish-dryrun": (PUBLISH,)}
    root = package == "npm"
    cli = "node ." if root else "npm"
    options = " --ignore-scripts" + ("" if root else " --workspace " + package)
    result = {"lint": (cli + " run lint" + options, cli + " run postlint" + options),
              "test": (cli + " test" + options,)}
    if root:
        result.update({"licenses": ("node . run licenses",), "smoke-tests": (SMOKE,),
                       "publish-dryrun": (PUBLISH,), "windows-shims": (SHIMS,)})
    if package == "@npmcli/docs":
        result["compare-docs"] = ("diff -r --color=always man/ man-update/ || true",)
    return result


def check_job(file, package, name, body, required):
    label = f"{file}/{name}"
    header, steps = body.split("    steps:\n")
    windows = name == "windows-shims"
    multi = name in ("test", "test-all") or (package == "release" and name != "lint-all")
    guard = "github.repository_owner == 'npm'"
    if name == "compare-docs":
        guard += " && github.event_name == 'pull_request'"
    require(re.findall(r"^    if: (.*)$", header, re.M) == ([] if windows else [guard]),
            f"{label} job condition changed")
    require("continue-on-error:" not in body, f"{label} ignores failures")
    if multi:
        _, block = header.split("    strategy:\n      fail-fast: false\n      matrix:\n")
        block, _ = block.split("    runs-on: ")
        hosts, versions, removed = matrix(block, label)
        expected_hosts = (LINUX,) if name in ("smoke-tests", "publish-dryrun") else PLATFORMS
        expected_nodes = ("26.x",) if package == "@npmcli/docs" else NODES
        expected_removed = tuple((INTEL, n) for n in expected_nodes if INTEL in expected_hosts)
        require((hosts, versions, removed) == (expected_hosts, expected_nodes, expected_removed),
                f"{label} unexpected hosts, versions or exclusions")
        runner, shell = "${{ matrix.platform.os }}", "${{ matrix.platform.shell }}"
        node, latest = "${{ matrix.node-version }}", "matrix.node-version"
    else:
        require("strategy:" not in header and "matrix:" not in header, f"{label} unexpected matrix")
        host = WINDOWS if windows else LINUX
        hosts, versions, removed = (host,), ("26.x",), ()
        runner, shell, node, latest = host.os, host.shell, "26.x", "'26.x'"
    require(header.endswith(f"    runs-on: {runner}\n    defaults:\n      run:\n        shell: {shell}\n"),
            f"{label} runner or shell mismatch")
    require(steps.count("        uses: actions/setup-node@") == 1 and
            re.findall(r"^          node-version: (.*)$", steps, re.M) == [node] and
            f"          check-latest: contains({latest}, '.x')\n" in steps,
            f"{label} Node selection changed")
    runs = re.findall(r"^        run: (.*)$", steps, re.M)
    for cmd in required:
        require(runs.count(cmd) == 1, f"{label} expected one invocation of {cmd}")
        step = next(s for s in steps.split("      - name: ") if f"        run: {cmd}\n" in s)
        require("        if:" not in step and "        shell:" not in step,
                f"{label} conditional command or shell override for {cmd}")
    if windows:
        require("        uses: Vampire/setup-wsl@" in steps and
                "        uses: cygwin/cygwin-install-action@" in steps and
                f"        run: {SHIMS}\n        env:\n          WINDOWS_SHIMS_TEST: true\n"
                "          CYGWIN_ROOT: ${{ steps.setup-cygwin.outputs.root }}\n" in steps,
                f"{label} WSL/Cygwin setup or required shim environment changed")

    def row(h, v):
        return dict(h._asdict(), node=v)

    return dict(workflow=file, package=package, job=name,
                targets=[row(h, v) for h in hosts for v in versions if (h, v) not in removed],
                excluded=[row(h, v) for h, v in removed])


def inventory(files):
    records = []
    for file, (package, content) in files.items():
        _, jobs = content.split("\njobs:\n")
        parts = re.split(r"^  (\S+):\n", jobs, flags=re.M)
        expected = commands(package)
        require(not parts[0] and parts[1::2] == list(expected), f"{file} job list changed")
        for name, body in zip(parts[1::2], parts[2::2], strict=True):
            records.append(check_job(file, package, name, body, expected[name]))
    return records


def windows_shims(source):
    """Inventory the shell loop in the actual test, including its required-tool policy."""
    _, tests = source.split("  const shells = Object.entries({\n")
    shell_block, tests = tests.split("  }).map(([name, cmd]) => {")
    shells = [line.strip().split(": ")[0].strip("'") for line in shell_block.splitlines()]
    require(shells == ["cmd", "powershell", "pwsh", "git", "user git", "wsl", "cygwin"],
            "Review the Windows shell list")
    _, cases = tests.split("  const tests = [\n")
    cases, _ = cases.split("\n  ]", 1)
    require(len(cases.splitlines()) == 8 and cases.count("fullPath: true") == 2 and
            "fail: WINDOWS_SHIMS_TEST" in tests and "t.fail(skip.reason)" in tests and
            "t.plan(shells.length)" in tests and "t.plan(tests.length)" in tests,
            "Review the Windows test plan and skip policy")
    return dict(shells=shells, cases_per_shell=len(cases.splitlines()))


def render(records):
    lines = [f"固定上游 `{REVISION}`。下列 `test` 任务按运行器列出启用和排除的组合数。",
             "", "| 包 | 工作流 | Linux | macOS | Windows | 排除 macOS Intel |",
             "| --- | --- | ---: | ---: | ---: | ---: |"]
    for job in records:
        if job["job"] == "test":
            counts = [sum(row["os"] == host.os for row in job["targets"]) for host in (LINUX, MAC, WINDOWS)]
            lines.append(f"| `{job['package']}` | `{job['workflow']}` | "
                         + " | ".join(map(str, (*counts, len(job["excluded"])))) + " |")
    return "\n".join(lines)


def check_elf(path, machine):
    with path.open("rb") as stream:
        header = stream.read(64)
    if (len(header) != 64 or header[:7] != b"\x7fELF\x02\x01\x01" or
            int.from_bytes(header[16:18], "little") not in (2, 3) or
            int.from_bytes(header[18:20], "little") != machine):
        raise ValueError(f"{path.name} is not an ELF64 little-endian image for machine {machine}")


def local_target():
    """Check only the actual host, manifests and existing build inputs, without executing them."""
    import package_release as release

    cpu, libc = platform.machine(), platform.libc_ver()
    machines = {"x86_64": ("x64", 62), "aarch64": ("arm64", 183)}
    require(sys.platform == "linux" and libc[0] == "glibc" and cpu in machines,
            f"Unsupported build host {sys.platform} {libc} {cpu}")
    arch, machine = machines[cpu]
    for extended in (False, True):
        package = release.manifest(with_workspaces=extended)
        require((package["os"], package["cpu"], package["libc"]) == (["linux"], [arch], ["glibc"]),
                f"Release metadata does not match this host (workspaces={extended})")
    native = ("vnpm", "vnpx", "vnpm-prefix")
    require(release.NATIVE == native and release.WORKSPACE_NATIVE == (*native, "vnpm-api", "vnpm-arborist"),
            "Review native package entries")
    for name in release.WORKSPACE_NATIVE:
        check_elf(BIN / name, machine)
    return dict(os=sys.platform, cpu=cpu, libc=libc, package_cpu=arch, binaries=release.WORKSPACE_NATIVE)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true", help="emit all declared and excluded targets")
    parser.add_argument("--local", action="store_true", help="also check the current Linux build after lake build")
    parser.add_argument("--write", action="store_true", help="regenerate only the table in docs/PLATFORMS.md")
    args = parser.parse_args()
    report = dict(revision=REVISION, jobs=inventory(sources()),
                  windows_shims=windows_shims(git("show", REVISION + ":test/bin/windows-shims.js")))
    if args.local:
        report["local"] = local_target()
    table = render(report["jobs"])
    before, current = DOC.read_text().split("<!-- matrix -->\n")
    current, after = current.split("\n<!-- /matrix -->")
    if args.write:
        require(DOC.resolve() == DOC, "Refusing to write through a symlink")
        DOC.write_text(before + "<!-- matrix -->\n" + table + "\n<!-- /matrix -->" + after)
    else:
        require(current == table, "Review the matrix and update docs/PLATFORMS.md")
    if args.json:
        print(json.dumps(report, ensure_ascii=False, indent=2))
    else:
        jobs = report["jobs"]
        tests = sum(len(row["targets"]) for row in jobs if row["job"] == "test")
        print(f"Pinned CI inventory: {len(jobs)} jobs, {tests} root/workspace test targets. No workflows run.")
        if args.local:
            print("Local manifests and ELF headers:", report["local"])


if __name__ == "__main__":
    main()
