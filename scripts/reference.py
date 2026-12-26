"""Read the pinned Git objects only. Execute npm exclusively in disposable directories."""

import io
import json
import os
from pathlib import Path
import stat
import subprocess
import tarfile
import tempfile


ROOT = Path(__file__).resolve().parents[1]
BIN = ROOT / ".lake/build/bin"
SOURCE = Path(os.environ.get("NPM_SRC", "~/projects/npm-src")).expanduser().resolve()
REVISION = "7acc37758c66bd6c7fb04d80e21b61c2e886a71a"


def _inspect_temp_root(directory):
    root = Path(directory)
    if not root.is_absolute() or ".." in root.parts:
        raise ValueError(f"Use an absolute temporary directory without '..': {directory!r}")
    try:
        # Walk from the filesystem root. Never traverse a linked component
        # or follow a marker, including a dangling link.
        for parent in (*reversed(root.parents), root):
            if not stat.S_ISDIR(parent.lstat().st_mode):
                raise ValueError(f"Temporary path is a link or not a directory: {parent}")
            for name in ("package.json", "node_modules", ".npmrc", ".git"):
                marker = parent / name
                try:
                    mode = marker.lstat().st_mode
                except FileNotFoundError:
                    continue
                # Some sandboxes provide a real, empty .git placeholder.
                if name == ".git" and stat.S_ISDIR(mode) and marker != root:
                    with os.scandir(marker) as entries:
                        if next(entries, None) is None:
                            continue
                raise ValueError(f"Project marker {marker} above temporary fixtures. "
                                 "Set TMPDIR to an isolated directory outside the project.")
    except OSError as error:
        raise ValueError(f"Cannot inspect temporary directory {root}: {error}") from error
    return root


def check_temp_root(directory=None):
    """Check the root that holds test trees, before creating any project.

    Pass an explicit directory when overriding TemporaryDirectory(dir=...).
    Nested fixture projects may intentionally contain any of these markers.
    """
    if directory is not None:
        return _inspect_temp_root(directory)
    for key in ("TMPDIR", "TEMP", "TMP"):
        if key in os.environ:
            requested = _inspect_temp_root(os.environ[key])
            actual = Path(tempfile.gettempdir())
            if actual != requested:
                raise ValueError(f"Refusing temporary directory fallback: {key}={requested}, "
                                 f"tempfile selected {actual}")
            return requested
    return _inspect_temp_root(tempfile.gettempdir())


def reference_command(npm, args, entry="npm-cli.js", *, default_engine=False):
    # A Node 24.21.0 exit hang in V8's background baseline compiler was
    # reproduced with local archive inputs. This is a VM scheduling flag,
    # never an npm option or an inherited NODE_OPTIONS setting.
    flags = []
    if (not default_engine and entry=="npm-cli.js" and args[:1]==["pack"] and
            any(a.endswith(".tgz") for a in args[1:])):
        flags.append("--no-concurrent-sparkplug")
    return ["node", *flags, "--no-global-search-paths", npm/"bin"/entry]


def export_reference(dest):
    # Build-only callers can put the exported files in their build tree.
    # Check the common test root, not the contents of the export.
    check_temp_root()
    if dest.resolve().is_relative_to(SOURCE):
        raise ValueError(f"Refusing to export inside the npm source tree: {dest}")
    # Avoid the working tree, including its ignored dependencies and absolute symlinks.
    archive = subprocess.check_output([
        "git", "--no-optional-locks", "-C", SOURCE, "archive", REVISION, "--",
        "package.json", "index.js", "bin", "lib", "node_modules",
        "test/fixtures/sigstore", "workspaces/libnpmpublish/test/fixtures",
        "test/lib/commands/help-search.js", "test/lib/commands/audit.js", "workspaces/arborist/test/query-selector-all.js",
        ":(glob)workspaces/arborist/test/fixtures/*/yarn.lock",
        "workspaces/arborist/bin",
        ":(glob)workspaces/*/lib/**", ":(glob)workspaces/*/package.json",
    ])
    with tarfile.open(fileobj=io.BytesIO(archive)) as tar:
        tar.extractall(dest, filter="data")
    for manifest in (dest / "workspaces").glob("*/package.json"):
        name = json.loads(manifest.read_text())["name"]
        link = dest / "node_modules" / name
        link.parent.mkdir(parents=True, exist_ok=True)
        link.symlink_to(manifest.parent, target_is_directory=True)


def isolated_env(base):
    for directory in ("project", "home", "prefix", "cache", "tmp"):
        (base / directory).mkdir()
    return {
        "PATH": os.environ["PATH"],
        "HOME": str(base / "home"),
        "TMPDIR": str(base / "tmp"),
        "NODE_DISABLE_COMPILE_CACHE": "1",
        "npm_config_cache": str(base / "cache"),
        "npm_config_prefix": str(base / "prefix"),
        "npm_config_userconfig": str(base / "home/.npmrc"),
        "npm_config_globalconfig": str(base / "prefix/npmrc"),
        "npm_config_offline": "true",
        "npm_config_update_notifier": "false",
    }
