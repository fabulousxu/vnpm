"""Offline signature verification with the pinned Sigstore seed. Do not contact a transparency service."""

import base64
from copy import deepcopy
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

from reference import isolated_env
from sigstore_runtime import install
from test_ports import guard


def check_sigstore(npm, binary):
    def run(root,bundles):
        cases=[json.dumps({"node":shutil.which("node"),"home":env["HOME"],"root":str(root),"bundle":b})
               for b in bundles]
        raw=subprocess.check_output(guard([], [binary,"sigstore"]),input=json.dumps(cases).encode(),
                                    cwd=npm,env=env,timeout=40)
        return json.loads(raw)

    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        app=Path(tmp)
        env=isolated_env(app)
        attested=[]
        for name in ("keyless-sigstore","valid-sigstore","valid-tuf-js"):
            raw=json.loads((npm/f"test/fixtures/sigstore/{name}-attestations.json").read_text())
            item, = [v["bundle"] for v in raw["attestations"] if v["predicateType"].startswith("https://slsa.dev/")]
            attested.append(item)
        invalid=deepcopy(attested)
        for item in invalid:
            dsse=item["dsseEnvelope"]
            dsse["payload"]=base64.b64encode(base64.b64decode(dsse["payload"])+b" ").decode()
        examples=npm/"workspaces/libnpmpublish/test/fixtures"
        archived=[json.loads((examples/(name+".json")).read_text())
                  for name in ("valid-bundle","invalid-signature-bundle")]
        missing,=run(app,attested[:1])
        if "runtime missing or invalid" not in missing:
            raise AssertionError(("missing runtime",missing))
        runtime=install(npm,app)
        results=run(app,attested+invalid+archived)
        if (results[:3]!=["verified"]*3 or len(results)!=8
                or results[3:6]!=["Sigstore failed (TLOG_BODY_ERROR)"]*3
                or results[6:]!=["Sigstore failed (TIMESTAMP_ERROR)"]*2):
            raise AssertionError(results)
        # Only the fresh private test copy is changed, never the pinned
        # archive, source tree or the installed provider.
        (runtime/"unexpected").write_text("unknown file")
        if run(app,attested[:1])!=[missing]:
            raise AssertionError("unexpected Sigstore runtime accepted")
        print(f"Sigstore: 3 SLSA signatures verified, 3 modified payloads and 2 timestamp failures rejected, "
              f"2 installation checks passed. Modified payload results: {results[3:6]}")
