"""Build distribution Markdown with the Lean renderer from pinned source pages."""

import io
import json
from pathlib import Path
import subprocess
import tarfile

from reference import BIN, REVISION, ROOT, SOURCE


def sources():
    prefix = Path("docs/lib/content")
    data = subprocess.check_output([
        "git", "--no-optional-locks", "-C", SOURCE, "archive", REVISION, "--", str(prefix),
    ])
    pages = {}
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        for entry in archive:
            if not entry.name.endswith(".md"):
                continue
            path = Path(entry.name).relative_to(prefix)
            name = path.as_posix()
            if (not entry.isfile() or len(path.parts) != 2 or ".." in path.parts or
                    name in pages or path.parts[0] not in {"commands", "configuring-npm", "using-npm"}):
                raise ValueError(f"Unexpected source page: {entry.name}")
            pages[name] = archive.extractfile(entry).read().decode()
    if len(pages) != 87:
        raise ValueError("Incomplete pinned Markdown sources")
    return pages


def generate(pages):
    raw = subprocess.check_output(
        [BIN / "vnpm-manual"], cwd=ROOT, input=json.dumps(pages).encode(), timeout=90)
    result = json.loads(raw)
    if not isinstance(result, dict) or result.keys() != pages.keys():
        raise AssertionError("Renderer changed the set of manual paths")
    return {path: text.encode() for path, text in result.items()}


def verified_markdown(target):
    """Keep the independent upstream Markdown build as a required byte oracle."""
    subprocess.run(["lake", "build", "vnpm-manual"], cwd=ROOT, check=True)
    pages = generate(sources())
    directory = target / "docs/content"
    expected = {p.relative_to(directory).as_posix(): p for p in directory.glob("*/*")}
    if pages.keys() != expected.keys():
        raise AssertionError("npm and vnpm manual paths differ")
    for name, page in pages.items():
        ref = expected[name]
        if ref.resolve() != ref or not ref.is_file() or ref.read_bytes() != page:
            raise AssertionError(f"Markdown differs from npm or is a linked path: {name}")
    return pages
