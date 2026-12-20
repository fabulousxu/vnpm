"""Stage download compares both displayed digests and the exact original bytes on disk."""

import json

from check_archive import package_bytes, tar_bytes
from check_cli import Case
from check_registry_cli import check_registry_cases, pair
from check_stage import CREDS, ID
from mock_registry import Reply


COMMAND = "stage download " + ID
PKG = {"name":"@s/p","version":"1.0.0"}
NAME = f"s-p-1.0.0-{ID}.tgz"
DEST = "project/"+NAME
DATA = package_bytes(PKG)
FLAGS = ("","--json","--silent","--color=always","--no-unicode")


def cases():
    # test/lib/commands/stage/download.js, missing manifest, raw and gzip
    # tarballs and write errors. The JSON report omits the stage suffix.
    for f in FLAGS:
        for arg in ("",ID+" x",ID+" x y","wrong-id",ID+"/tarball",ID.upper()):
            yield Case(f"stage download {arg} {f}"),Reply(DATA)
        for pkg in (PKG, PKG|{"name":"pkg"}, PKG|{"_id":"overridden"},
                    {"name":"with-hyphen","version":"1.0.0-beta+5"},{"name":"p"},{"name":"p","version":None},
                    {"name":"p","version":1},{"name":None},{"name":42},{}, {"version":"1"}):
            for compressed in (True,False):
                data = package_bytes(pkg,compressed,{"package/a.js":"code","package/folder/":None,
                    "package/test.sh":"# shell","package/node_modules/@s/sub/name":"bundled",
                    "package/bin":bytes(range(256)),"package/LICENSE":"text"})
                yield Case(f"{COMMAND} {f}",files=CREDS),Reply(data)
        for flags in ("--dry-run","--pack-destination=elsewhere","--otp=987654"):
            yield Case(f"{COMMAND} {flags} {f}",files=CREDS),Reply(DATA)
        for c in (Case(f"{COMMAND} {f}",dirs=(DEST,)),Case(f"{COMMAND} {f}",files={DEST:"old"}),
                  Case(f"{COMMAND} {f}",files={DEST:"old"},executable=(DEST,)),
                  Case(f"{COMMAND} {f}",cwd="project/subdir",files={"project/package.json":json.dumps(PKG)})):
            yield c,Reply(DATA)
        for data in (b"",b"bad",tar_bytes({"package/lib":"file"}),tar_bytes({"other/package.json":json.dumps(PKG)}),
                     tar_bytes({"package/package.json":"{"}),tar_bytes({"package/package.json":"null"}),
                     tar_bytes({"package/package.json":"[]"}),tar_bytes({"package/package.json":"invalid"}),
                     tar_bytes({"package/package.json":json.dumps(PKG)}, links={"package/bin":"package.json"}),
                     b"\x1f\x8bABC",b"\x1f\x8b\x08\x00foo",b"\x1f\x8b\x08\xfeabcde",DATA[:-4],DATA[:-8]+b"00000000"):
            yield Case(f"{COMMAND} {f}"),Reply(data)
        for res in (Reply({},404),Reply({"error":"denied"},403),Reply({},401,{"www-authenticate":"OTP"}),
                    Reply({},500),Reply(DATA,200,{"npm-notice":"example"})):
            yield Case(f"{COMMAND} {f}",files=CREDS),res


class Duplicate(dict):
    def items(self):
        name = "package/package.json"
        return [(name,json.dumps({"name":"wrong","version":"1"})),(name,json.dumps(PKG))]


def boundaries(npm,binary,isolated_env):
    count=0
    for f in ("","--json","--color=always"):
        for kind,data,extra in [
            ("symlink",DATA,{"links":{DEST:"../other"},"files":{"other":"untouched"}}),
            ("duplicate",tar_bytes(Duplicate()),{}),
            ("traversal",package_bytes(PKG|{"version":"v/../rewritten"}),{}),
            ("separator",package_bytes(PKG|{"name":"a/b/c"}),{"dirs":("project/a-b",)}),
        ]:
            c = Case(f"{COMMAND} {f}",**extra)
            a,b = pair("stage_download",(f"safe-{count}",(c,Reply(data))),npm,binary,isolated_env)
            path = {"symlink":"other","duplicate":DEST,"traversal":f"project/rewritten-{ID}.tgz",
                    "separator":f"project/a-b/c-1.0.0-{ID}.tgz"}[kind]
            expected = dict(a[3])
            if expected.pop(path)!=("file",0o644,data):
                raise AssertionError((kind,c,a))
            if kind=="symlink":
                expected[path]=("file",0o644,b"untouched")
            msg = b"Multiple package.json" if kind=="duplicate" else b"EPACKUNSAFE"
            if (a[0]!=0 or b[0]!=1 or msg not in b[2] or b[3]!=expected or b[4]!=a[4] or
                    [r[:2] for r in b[4]]!=[("GET",f"/-/stage/{ID}/tarball")]):
                raise AssertionError((kind,c,a,b))
            count+=1
    print(f"Stage download: {count} safeguards for archive and local destination independently checked.")


def check_stage_download(npm,binary,isolated_env):
    check_registry_cases("stage_download",list(cases()),npm,binary,isolated_env)
    boundaries(npm,binary,isolated_env)
