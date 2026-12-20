"""Exercise the registry transport below commands against npm-registry-fetch."""

from concurrent.futures import ThreadPoolExecutor
import base64
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import time

from check_cli import snapshot, worker_count
from check_fetch import normalize_cache
from mock_registry import Registry, Reply, compare_results
from reference import BIN, isolated_env
from test_ports import guard


ORACLE = """
const fetch = require("npm-registry-fetch")
;(async () => {
  const chunks = []
  for await (const chunk of process.stdin) chunks.push(chunk)
  const inputs = JSON.parse(Buffer.concat(chunks).toString("utf8"))
  const results = []
  for (const input of inputs) {
    const { base, url, method, cache, body, mime, retry } = JSON.parse(input)
    const opts = {
      registry:base, cache:cache+'/_cacache', method, fetchRetries:retry ? 1 : 0,
      fetchRetryMintimeout:1, fetchRetryMaxtimeout:1,
      userAgent:"vnpm-test", npmCommand:"write-test", authType:"web"
    }
    if (body !== undefined) {
      opts.body = Buffer.from(body,"base64")
      opts.headers = {"content-type":mime}
    }
    try {
      const r = await fetch(url, opts)
      results.push([String(r.status),(await r.buffer()).toString("base64")])
    } catch (e) { results.push(["error",e.code]) }
  }
  console.log(JSON.stringify(results))
})()
"""


def operation(method, data=None, mime="application/json", **options):
    op = dict(method=method, **options)
    if data is not None:
        op.update(body=base64.b64encode(data).decode(), mime=mime)
    return op


def scenarios():
    val = b'{"hello":"@/path\\\\file\\"\\n"}'
    for method in ("PUT","DELETE","POST","PATCH"):
        data = None if method=="DELETE" else val
        change = operation(method,data)
        for status in (200,201,202,204,400,401,403,404,409,422,429,500):
            yield [change],status,"regular",1
        for status in (301,302,303,307,308):
            yield [change],status,"redirect",2
        for status in (429,500):
            yield [dict(change,retry=True)],status,"retry",1 if method=="POST" else 2
        for status in (200,204,400,409):
            yield [operation("GET"),change,operation("GET")],status,"invalidate",3 if status<400 else 2
    for method in ("POST","PUT"):
        yield [operation(method)],201,"regular",1
        for data in [b"",b"@/not-a-file",bytes(range(256)),bytes(range(256))*4097,
                     b"\x00\r\nheader=other\r\n", "中🚀".encode()]:
            yield [operation(method,data,"application/octet-stream")],200,"regular",1


def run(binary, npm, root, server, ops, index, reference):
    root.mkdir()
    env = isolated_env(root)
    cmd = ["node","--no-global-search-paths","-e",ORACLE] if reference else [binary,"submit"]
    inputs = []
    for opts in ops:
        req = dict(base=server.url+"api/",url=server.url+"api/p",cache=str(root/"cache"))
        req.update(opts)
        inputs.append(json.dumps(req))
    server.requests.clear()
    start = time.time_ns()//1_000_000
    r = subprocess.run(guard([server.server.server_port],cmd),cwd=npm,env=env,input=json.dumps(inputs).encode(),
                       capture_output=True,timeout=40)
    end = time.time_ns()//1_000_000
    raw = BIN.parent / "submit-raw" / f"{index}-{'npm' if reference else 'vnpm'}"
    files = normalize_cache(snapshot(root),raw,start,end)
    shutil.rmtree(root)
    return r.returncode,r.stdout,r.stderr,files,list(server.requests)


def scenario(npm, binary, index, test):
    ops,status,mode,count = test

    def reply(base, method, path, headers, body):
        if mode=="invalidate" and method=="GET":
            return Reply(b'{"warm":true}',headers={"cache-control":"max-age=7200"})
        if mode=="redirect":
            if path=="/api/p":
                return Reply(b"",status,headers={"location":"next","cache-control":"no-store"})
            return Reply(b"final")
        if mode=="retry" and len(server.requests)>1:
            return Reply(b"retried")
        return Reply(b"" if status==204 else b'{"response":true}',status)

    with Registry(reply) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
        root = Path(td)/"fixture"
        a,b = [run(binary,npm,root,server,ops,index,ref) for ref in (True,False)]
        if a[0] or len(a[4]) != count:
            raise AssertionError((index,status,mode,a[:3],len(a[4]),count))
        return a,b


def blocked(npm, binary):
    ops = [operation("PUT", b"private", dry=True), operation("POST", b"data", offline=True),
           operation("DELETE", base="http://127.0.0.1:1/"), operation("PUT", b"original")]
    for dest in ("/other", "http://127.0.0.1:1/api/foreign", "/api/%2E%2e/escape"):
        def redirect(*args):
            return Reply(b"",307,{"location":dest,"cache-control":"no-store"})
        with Registry(redirect) as server, tempfile.TemporaryDirectory(dir=npm.parent) as td:
            result = run(binary,npm,Path(td)/"fixture",server,ops,"guard",False)
            sent = [(m,p,b) for m,p,h,b in result[4]]
            if (result[0] or result[2] or sent != [("PUT","/api/p",b"original")] or
                    json.loads(result[1]) != [["dry"],["error","ENOTCACHED"],["error","EUNSAFEURL"],
                                              ["error","EUNSAFEREDIRECT"]]):
                raise AssertionError((dest, result))


def check_submit(npm, binary):
    def check(item):
        compare_results(f"registry transport {item[0]}", *scenario(npm,binary,*item))
    tests = list(scenarios())
    with ThreadPoolExecutor(max_workers=worker_count()) as pool:
        list(pool.map(check,enumerate(tests)))
    blocked(npm,binary)
    print(f"Registry write transport: {len(tests)} request sequences match. 12 policy outcomes verified.")
