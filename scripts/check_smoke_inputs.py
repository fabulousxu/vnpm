"""Audit the pinned large-install.js inputs without starting npm or a registry."""

import argparse
import base64
import hashlib
import io
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from reference import REVISION, SOURCE
from smoke_registry import ABBREV_ARCHIVE, fixture_dispatch


PROJECT = "smoke-tests/test/fixtures/large-install/"
CONTENT = "workspaces/arborist/test/fixtures/registry-mocks/content/"
GROUPS = ("dependencies", "devDependencies")
ARCHIVES = (".tgz", ".tar", ".tar.gz")
REGISTRY = "https://registry.npmjs.org"
PACKAGE = r"(?:@[\w-][\w.-]*/)?[\w-][\w.-]*"
LOCATION = re.compile(rf"(?:node_modules/{PACKAGE}/)*node_modules/{PACKAGE}", re.ASCII)


def document(content):
    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"duplicate JSON key: {key}")
            result[key] = value
        return result

    return json.loads(content, object_pairs_hook=unique)


def integrity(data):
    return "sha512-" + base64.b64encode(hashlib.sha512(data).digest()).decode("ascii")


def git(*args, data=None):
    # Do not consult user configuration, replace refs or a partial clone's remote.
    env = {"PATH": os.defpath, "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1",
           "GIT_NO_LAZY_FETCH": "1", "GIT_ALLOW_PROTOCOL": "", "GIT_TERMINAL_PROMPT": "0"}
    return subprocess.check_output(
        ["git", "--no-optional-locks", "--no-replace-objects", "-C", SOURCE, *args],
        input=data, env=env)


def fixtures(names):
    """Read regular test blobs directly. Never resolve links or unpack archives."""
    metadata = {CONTENT + name.removeprefix("@") + suffix
                for name in names for suffix in (".min.json", ".json")}
    selected = []
    for row in git("ls-tree", "-rz", REVISION).split(b"\0"):
        if not row:
            continue
        info, path = row.split(b"\t", 1)
        mode, kind, oid = info.split()
        path = path.decode()
        if mode not in (b"100644", b"100755") or kind != b"blob":
            continue
        if path in metadata or ("/test/fixtures/" in "/" + path and path.endswith(ARCHIVES)):
            selected.append((path, oid))

    # Limit peak memory while amortizing process startup over many small archives.
    for offset in range(0, len(selected), 32):
        batch = selected[offset:offset + 32]
        stream = io.BytesIO(git("cat-file", "--batch", data=b"".join(oid + b"\n" for _, oid in batch)))
        for path, oid in batch:
            actual, kind, size = stream.readline().split()
            if actual != oid or kind != b"blob":
                raise ValueError(f"unexpected object for {path}")
            content = stream.read(int(size))
            if len(content) != int(size) or stream.read(1) != b"\n":
                raise ValueError(f"incomplete object for {path}")
            yield path, content
        if stream.read(1):
            raise ValueError("unexpected trailing Git output")


def archive(name, version, url, sri, archives):
    # This specific lock and its advertised direct versions use canonical
    # registry URLs and a single SHA-512 SRI. Do not guess at other formats.
    expected = f"{REGISTRY}/{name}/-/{name.split('/')[-1]}-{version}.tgz"
    if not isinstance(sri, str) or not sri.startswith("sha512-"):
        raise ValueError(f"expected SHA-512 reference: {name}@{version}")
    digest = base64.b64decode(sri.removeprefix("sha512-"), validate=True)
    if (not re.fullmatch(PACKAGE, name, re.ASCII) or
            not re.fullmatch(r"\d+\.\d+\.\d+(?:[-+][\w.-]+)?", version, re.ASCII) or
            url != expected or len(digest) != 64 or
            sri != "sha512-" + base64.b64encode(digest).decode("ascii")):
        raise ValueError(f"unexpected archive reference: {name}@{version}")
    return {"resolved": url, "integrity": sri, "archives": sorted(archives.get(sri, []))}


def probe(dispatch, path):
    headers = {"host": "registry.npmjs.org", "accept": "application/vnd.npm.install-v1+json"}
    reply = dispatch(REGISTRY, "GET", path, headers, b"")
    if reply.status not in (200, 404) or (reply.status == 200 and not isinstance(reply.body, bytes)):
        raise ValueError(f"unexpected offline fixture response for {path}: {reply.status}")
    return reply


def probe_archive(dispatch, row):
    reply = probe(dispatch, row["resolved"].removeprefix(REGISTRY))
    actual = integrity(reply.body) if reply.status == 200 else None
    return {"status": reply.status, "integrity": actual, "matched": actual == row["integrity"]}


def lock_inventory(packages, archives):
    rows = {}
    for location, entry in sorted(packages.items()):
        if not location:
            continue
        if not LOCATION.fullmatch(location):
            raise ValueError(f"unexpected location {location}")
        name = entry.get("name", location.rsplit("node_modules/", 1)[1])
        version, url, sri = entry["version"], entry["resolved"], entry["integrity"]
        source = archive(name, version, url, sri, archives)
        row = rows.setdefault(url, {
            "name": name, "version": version, **source, "locations": [],
        })
        if (row["name"], row["version"], row["integrity"]) != (name, version, sri):
            raise ValueError(f"conflicting lock records for {url}")
        flags = ("dev", "optional", "devOptional", "os", "cpu", "hasInstallScript")
        row["locations"].append({"path": location, **{k: entry[k] for k in flags if k in entry}})
    return [rows[url] for url in sorted(rows)]


def locked_rows(packages, archives, dispatch):
    rows = lock_inventory(packages, archives)
    for row in rows:
        row["endpoint"] = probe_archive(dispatch, row)
    return rows


def request_kind(spec):
    # This is an inventory of the pinned manifest, not a SemVer resolver.
    if re.fullmatch(r"\d+\.\d+\.\d+", spec, re.ASCII):
        return "version"
    if re.fullmatch(r"[a-zA-Z][\w.-]*|\d+\.\d+\.", spec, re.ASCII):
        return "tag"
    raise ValueError(f"unsupported direct request: {spec}")


def candidate(name, spec, doc, path, archives):
    if doc["name"] != name or not isinstance(doc["versions"], dict):
        raise ValueError(f"unexpected metadata for {path}")
    # Never substitute a locked version for an absent tag.
    version = spec if request_kind(spec) == "version" else doc.get("dist-tags", {}).get(spec)
    if version not in doc["versions"]:
        return {"path": path, "advertisedVersion": None}
    package = doc["versions"][version]
    if (package["name"], package["version"]) != (name, version):
        raise ValueError(f"inconsistent metadata for {name}@{version}")
    dist = package["dist"]
    source = archive(name, version, dist["tarball"], dist["integrity"], archives)
    return {"path": path, "advertisedVersion": version, **source}


def root_rows(project, packages, metadata, archives, dispatch):
    for group in GROUPS:
        if project[group] != packages[""][group]:
            raise ValueError(f"lock root disagrees with {group}")
        for name, spec in sorted(project[group].items()):
            locked = packages["node_modules/" + name]
            if locked.get("name", name) != name:
                raise ValueError(f"unexpected direct alias: {name}")
            kind = request_kind(spec)
            if kind == "version" and spec != locked["version"]:
                raise ValueError(f"lock disagrees with direct version: {name}@{spec}")
            candidates = []
            for suffix in (".min.json", ".json"):
                path = CONTENT + name.removeprefix("@") + suffix
                if path not in metadata:
                    continue
                doc = metadata[path]
                choice = candidate(name, spec, doc, path, archives)
                choice["lockedVersionPresent"] = locked["version"] in doc["versions"]
                candidates.append(choice)
            advertised = any(c["advertisedVersion"] for c in candidates)
            status = "advertised" if advertised else ("unlisted" if candidates else "absent")
            path = "/" + name.replace("/", "%2f")
            reply = probe(dispatch, path)
            endpoint = {"path": path, "status": reply.status}
            if reply.status == 200:
                endpoint.update(candidate(name, spec, document(reply.body), path, archives))
                if endpoint["advertisedVersion"]:
                    endpoint["archive"] = probe_archive(dispatch, endpoint)
            yield {"group": group, "name": name, "spec": spec, "kind": kind, "lockedVersion": locked["version"],
                   "lockedUrl": locked["resolved"], "lockedArchivePresent": locked["integrity"] in archives,
                   "status": status, "metadata": candidates, "endpoint": endpoint}


def audit(project, lock, blobs, dispatch):
    if lock["lockfileVersion"] != 3:
        raise ValueError("expected the pinned v3 lock")
    archives, metadata = {}, {}
    seen = set()
    for path, content in blobs:
        if path in seen:
            raise ValueError(f"duplicate fixture path: {path}")
        seen.add(path)
        if path.endswith(ARCHIVES):
            archives.setdefault(integrity(content), []).append(path)
        else:
            metadata[path] = document(content)
    locked = locked_rows(lock["packages"], archives, dispatch)
    roots = list(root_rows(project, lock["packages"], metadata, archives, dispatch))
    if not locked or not roots:
        raise ValueError("empty large-install inputs")
    references = {row["resolved"]: row["integrity"] for row in locked}
    for root in roots:
        for choice in [*root["metadata"], root["endpoint"]]:
            if choice.get("advertisedVersion"):
                url, sri = choice["resolved"], choice["integrity"]
                if references.setdefault(url, sri) != sri:
                    raise ValueError(f"conflicting metadata for {url}")
    summary = {
        "archives": sum(map(len, archives.values())), "metadataFiles": len(metadata),
        "arboristArchives": sum(p.startswith(CONTENT) for paths in archives.values() for p in paths),
        "urls": len(locked),
        "matchedUrls": sum(bool(row["archives"]) for row in locked),
        "servedUrls": sum(row["endpoint"]["matched"] for row in locked),
        "slots": sum(len(row["locations"]) for row in locked),
        "matchedSlots": sum(len(row["locations"]) for row in locked if row["archives"]),
        "scriptSlots": sum(bool(loc.get("hasInstallScript")) for row in locked for loc in row["locations"]),
        "roots": len(roots),
        "matchedLockedRoots": sum(row["lockedArchivePresent"] for row in roots),
        "advertisedWithArchive": sum(any(c.get("archives") for c in row["metadata"]) for row in roots),
        "servedRoots": sum(bool(row["endpoint"].get("archive", {}).get("matched")) for row in roots),
        **{status: sum(row["status"] == status for row in roots)
           for status in ("absent", "unlisted", "advertised")},
    }
    return {"summary": summary, "locked": locked, "unlockedRoots": roots}


def stage_proxy(content):
    # Materialize the three proxy fixtures for the real, in-process smoke
    # dispatcher. Other inputs stay in memory. No TLS service or npm is started.
    for name in ("abbrev.min.json", "abbrev.json", ABBREV_ARCHIVE[1:]):
        path = content / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(git("cat-file", "blob", REVISION + ":" + CONTENT + name))


def pinned_report():
    project, lock = [document(git("cat-file", "blob", REVISION + ":" + PROJECT + name))
                     for name in ("package.json", "package-lock.json")]
    names = {name for group in GROUPS for name in project[group]}
    with tempfile.TemporaryDirectory(prefix="vnpm-smoke-inventory-") as tmp:
        content = Path(tmp)
        stage_proxy(content)
        report = audit(project, lock, fixtures(names), fixture_dispatch(content))
    return {"revision": REVISION, "project": PROJECT, **report}


def missing_inputs(summary):
    return (summary["matchedUrls"] != summary["urls"] or summary["servedUrls"] != summary["urls"] or
            summary["advertisedWithArchive"] != summary["roots"] or summary["servedRoots"] != summary["roots"])


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true", help="include every URL, location and root request")
    args = parser.parse_args(argv)
    try:
        report = pinned_report()
    except (OSError, subprocess.CalledProcessError, ValueError, KeyError, TypeError, AssertionError) as error:
        print(f"Cannot audit pinned smoke inputs: {error}", file=sys.stderr)
        return 2
    s = report["summary"]
    if args.json:
        print(json.dumps(report, indent=2, sort_keys=True))
    else:
        print(f"large-install.js at {REVISION} (inventory only, no smoke run)")
        print(f"Test archives: {s['archives']} including {s['arboristArchives']} in registry-mocks")
        print(f"Locked SHA-512 matches: {s['matchedUrls']}/{s['urls']} URLs, "
              f"{s['matchedSlots']}/{s['slots']} slots. Install script flags: {s['scriptSlots']}.")
        print(f"Unlocked direct requests: {s['roots']}, missing metadata: {s['absent']}, "
              f"version or tag unlisted: {s['unlisted']}, advertised: {s['advertised']}, "
              f"with matching archive: {s['advertisedWithArchive']}.")
        print(f"Smoke dispatcher: {s['servedUrls']}/{s['urls']} locked archives, "
              f"{s['servedRoots']}/{s['roots']} direct metadata and archive pairs.")
    return int(missing_inputs(s))


if __name__ == "__main__":
    sys.exit(main())
