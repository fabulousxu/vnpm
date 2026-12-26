"""End-to-end counterparts of test/lib/utils/validate-lockfile.js and
test/lib/commands/ci.js ('should throw error when ideal inventory mismatches virtual').

Exercise multiple errors in one invocation. In particular a newly placed link
and its physical target are separate inventory rows even with the same label.
"""

from itertools import product

from check_install_cli import dry, pair as preview_pair, with_lock
from check_install_patch import DRIFT, MODIFY
from check_install_registry import integrity
from check_ls import files
from check_reify import install, pair


APP = {"name": "app", "version": "1.0.0"}
VERSIONS = {"foo": "1.0.0", "bar": "2.0.0", "baz": "3.0.0"}
KEEP = "project/node_modules/old/tool"
FLAGS = ("", "--dry-run", "--package-lock-only")


def fixture(root, slots, data, flag, version=4):
    lock = {**APP, "lockfileVersion": version, "requires": True, "packages": {"": root, **slots}}
    data = {**files({"": root}), **data, KEEP: "keep", "project/node_modules/.cache/kept": "cache",
            "project/node_modules/.package-lock.json": "{}"}
    return install("ci --offline --no-fund " + flag, with_lock(data, lock), text=flag == "--dry-run",
                   executable=(KEEP,), links={"project/node_modules/.bin/held": "../old/tool"})


def link_cases():
    # 'missing virtualTree inventory' and 'mismatching versions on inventory'.
    for workspace, state in product((False, True), ("missing", "stale", "existing", "combined", "clean")):
        root = {**APP, "workspaces": ["members/*"]} if workspace else {
            **APP, "dependencies": {n: f"file:{n}" for n in VERSIONS}}
        data, slots = {}, {}
        for name, version in VERSIONS.items():
            loc = f"members/{name}" if workspace else name
            pkg = {"name": name, "version": version}
            data.update(files({loc: pkg}))
            data[f"project/{loc}/node_modules/.cache/kept"] = "child"
            key = "node_modules/" + name
            if state == "clean":
                slots[key] = {"resolved": loc, "link": True}
            elif state != "missing":
                slots[key] = {"version": "0.0.1",
                              "resolved": f"https://registry.npmjs.org/{name}/-/{name}-0.0.1.tgz"}
            if state in ("existing", "clean"):
                slots[loc] = pkg
        messages = []
        if state != "clean":
            # Placement processes these dependency names in English order.
            for name in ("bar", "baz", "foo"):
                label = f"{name}@{VERSIONS[name]}"
                if state == "missing":
                    messages.append(f"Missing: {label} from lock file")
                else:
                    messages.append(f"Invalid: lock file's {name}@0.0.1 does not satisfy {label}")
                if state != "existing":
                    messages.append(f"Missing: {label} from lock file")
        if state == "combined":
            root["packageExtensions"] = {"bar": {"dependencies": {"foo": "1.0.0"}}}
            data["project/.npm-extension.cjs"] = "throw new Error('must not execute')"
            messages.extend(["Missing: packageExtensions state from lock file",
                             "Missing: .npm-extension state from lock file"])
        for flag in ("",) if state == "clean" else FLAGS:
            yield f"{workspace=}/{state}/{flag}", fixture(root, slots, data, flag), messages


def patch_cases():
    # 'mismatching patch integrity or path' and
    # 'lock file records a patch package.json no longer declares'.
    for state, flag in product(("drift", "stray", "combined"), FLAGS):
        root = {**APP, "dependencies": VERSIONS}
        slots, data = {}, {}
        for name, version in VERSIONS.items():
            slots["node_modules/" + name] = {
                "version": version, "resolved": f"https://registry.npmjs.org/{name}/-/{name}-{version}.tgz"}
            data[f"project/patches/{name}.patch"] = MODIFY
        slots["node_modules/foo"]["patched"] = {
            "path": "patches/foo.patch", "integrity": integrity(DRIFT.encode())}
        slots["node_modules/bar"]["patched"] = {
            "path": "patches/moved.patch", "integrity": integrity(MODIFY.encode())}
        if state == "stray":
            messages = [f"Invalid: lock file records a patch for {name}@{VERSIONS[name]} "
                        "that package.json no longer declares" for name in ("foo", "bar")]
        else:
            root["patchedDependencies"] = {name: f"patches/{name}.patch" for name in VERSIONS}
            messages = [f"Invalid: patch for {name}@{VERSIONS[name]} "
                        "does not match the patch recorded in the lock file"
                        for name in ("foo", "bar")]
            messages.append("Invalid: package.json declares a patch for baz@3.0.0 "
                            "that the lock file does not record "
                            "(it may have been skipped with --ignore-patch-failures). "
                            "Fix the patch and reinstall, or remove its patchedDependencies entry")
        if state == "combined":
            slots[""] = {**root, "packageExtensionsHash": "sha512-old"}
            data["project/.npm-extension.cjs"] = "throw new Error('must not execute')"
            messages.extend(["Invalid: lock file records packageExtensions state but package.json has none",
                             "Missing: .npm-extension state from lock file"])
        yield f"patch/{state}/{flag}", fixture(root, slots, data, flag), messages


def self_links():
    # A directory at its own installation location contributes only one row.
    for name, version in product(("foo", "@scope/foo"), (3, 4)):
        path = f"node_modules/{name}"
        root = {**APP, "dependencies": {name: f"file:{path}"}}
        data = files({path: {"name": name, "version": "2.0.0"}})
        yield f"self/{name}/v{version}", root, data, version, [f"Missing: {name}@2.0.0 from lock file"]


def check_cleanup(label, case, after):
    for path in (KEEP, "project/node_modules/.bin/held", "project/node_modules/.cache/kept"):
        if path in after:
            raise AssertionError((label, "stale root files", path, after))
    workspace = "project/members/foo/package.json" in case.files
    for name in VERSIONS:
        target = f"members/{name}" if workspace else name
        if after.get("project/node_modules/" + name) != ("link", "../" + target):
            raise AssertionError((label, "missing installed link", name, after))
        marker = f"project/{target}/node_modules/.cache/kept"
        if (marker in after) == workspace:
            raise AssertionError((label, "only workspace members should be cleaned", marker, after))


def check_ci_sequences(npm, binary, isolated_env):
    cases = [*link_cases(), *patch_cases()]
    previews = []
    for label, root, data, version, messages in self_links():
        for flag in FLAGS:
            cases.append((f"{label}/{flag}", fixture(root, {}, data, flag, version), messages))
        lock = {**APP, "lockfileVersion": version, "requires": True, "packages": {"": root}}
        project = with_lock({**files({"": root}), **data}, lock)
        previews.append((label, dry("install --offline --no-fund", project)))
    for i, (label, case, messages) in enumerate(cases):
        # pair also compares every file before/after EUSAGE on each side.
        original, actual = pair(npm, binary, isolated_env, case, f"ci-sequences-{i}")
        if original != actual:
            raise AssertionError((label, original, actual))
        code, _, err, after = original
        if messages:
            lines = [line for line in err.splitlines()
                     if line.startswith((b"npm error Invalid:", b"npm error Missing:"))]
            if (code != 1 or b"npm error code EUSAGE\n" not in err or
                    lines != [b"npm error " + message.encode() for message in messages]):
                raise AssertionError((label, "unexpected validation result", code, err))
        else:
            if code or err:
                raise AssertionError((label, "expected successful cleanup", code, err, after))
            check_cleanup(label, case, after)
    for i, (label, case) in enumerate(previews):
        original, actual = preview_pair(npm, binary, isolated_env, case, f"ci-self-{i}")
        if original != actual or original[0] or original[2]:
            raise AssertionError((label, "self-link installation preview", original, actual))
    print(f"ci validation and cleanup: {len(cases)} offline CLI pairs and {len(previews)} previews match.")
