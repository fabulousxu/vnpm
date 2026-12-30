"""General npm CLI comparison against a fresh loopback registry at the same URL."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import nullcontext
from dataclasses import replace
from pathlib import Path
import shutil
import subprocess
import tempfile

from check_cli import worker_count
from check_fetch import normalize_cache
from mock_registry import Registry, compare_results, run_cli
from reference import BIN
from test_ports import guard

INSTALL_CASES = {"matrix-option", "install_registry", "install_patch", "patch_catalog", "patch_add", "patch_commit", "patch_update",
                 "install_global", "link", "install_linked", "install_bundles", "workspace_update", "dependency_scripts",
                 "linked_scripts", "link_scripts", "patch_scripts", "exec_registry", "external_init", "module_install",
                 "pack_registry", "package_url", "matrix", "deprecate", "dist_tag", "oidc", "publish_cli", "publish_sources", "publish_provenance", "unpublish", "stage", "stage_download", "whoami", "logout", "membership", "access", "owner", "trust", "mfa", "login", "web_mfa", "token", "profile", "two_factor", "query_vuln", "audit_bulk", "quick_audit", "audit_fix", "audit_cli"}


def pair(title, item, npm, binary, isolated_env, *, shared_registry=None):
    i, (case, route) = item
    if not callable(route):
        reply = route
        route = lambda *_: reply
    results = []
    ordered = title in {"module_install", "diff_cli", "quick_audit", "audit_fix", "audit_cli"}
    registry = Registry(route, accept_order=ordered) if shared_registry is None else nullcontext(shared_registry)
    with registry as server, tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root = Path(tmp) / "fixture"
        def expand(value):
            if not isinstance(value, str):
                return value
            return value.replace("{URL}", server.url).replace("{AUTH_SCOPE}", server.url.removeprefix("http:"))

        case = replace(case, files={k: expand(v) for k, v in case.files.items()},
                       env={k: expand(v) for k, v in case.env.items()})
        for label, cmd in [("npm", ["node", "--no-global-search-paths", npm / "bin/npm-cli.js"]),
                           ("vnpm", [binary])]:
            if title in INSTALL_CASES:
                cmd = guard([server.server.server_port], cmd)
            r = run_cli(server, root, case, cmd, isolated_env,
                        stdin=subprocess.DEVNULL if title in {"matrix", "matrix-option", "login", "web_mfa", "token", "profile", "two_factor", "query_vuln", "audit_bulk", "quick_audit", "audit_fix", "audit_cli"} else None)
            if any("/_cacache/index-v5/" in k for k in r.files):
                r.files = normalize_cache(r.files, BIN.parent / f"{title}-raw" / f"{i}-{label}", r.start, r.end,
                                          pacote=title in INSTALL_CASES | {"tarball", "diff_cli", "bundles", "completion-archive"},
                                          audit=title in {"quick_audit", "audit_fix", "audit_cli"})
            if (title == "matrix" or (title == "matrix-option" and r.code == 0)) and case.args[0] == "sbom":
                from check_sbom import normalize
                dest=BIN.parent/f"{title}-raw"/f"{i}-{label}"/"stdout"
                dest.parent.mkdir(parents=True,exist_ok=True)
                dest.write_bytes(r.stdout)
                r.stdout,uid=normalize(r.stdout,r.start*1_000_000,r.end*1_000_000)
                if label=="npm":
                    first_uid=uid
                elif uid==first_uid:
                    raise AssertionError("reused SBOM document UUID")
            if title in {"quick_audit", "audit_fix"}:
                from check_install_cli import TIME, checked_time
                if TIME.search(r.stdout):
                    dest = BIN.parent / f"{title}-raw" / f"{i}-{label}" / "stdout"
                    r.stdout = checked_time(r.stdout, r.end-r.start, dest)
            if title == "matrix-option" and case.args[0] == "ping" and r.code == 0:
                from check_ping import normalized
                results.append(normalized(r, BIN.parent / f"{title}-raw" / f"{i}-{label}", require_both=True))
            else:
                results.append(r.result())
            shutil.rmtree(root)
    return results


def check_registry_cases(title, cases, npm, binary, isolated_env):
    def compare(item):
        a, b = pair(title, item, npm, binary, isolated_env)
        compare_results(f"{title} {item[0]}: {item[1][0].args}", a, b)

    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(compare, enumerate(cases)))
    print(f"{title}: {len(cases)} CLI cases match (exit, streams, files and HTTP requests).")
