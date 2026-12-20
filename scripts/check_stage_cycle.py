"""Staging and revisioned unpublish on one private in-memory registry per package."""

import base64
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import time
from urllib.parse import urlsplit

from check_cli import Case, fixture, snapshot
from check_stage import ID
from mock_registry import Registry, Reply, compare_results
from check_fetch import normalize_cache
from reference import BIN, reference_command
from test_ports import guard


class Packages:
    def __init__(self,name):
        self.name = name
        self.key = name.replace("/","%2f")
        self.reset()

    def reset(self):
        self.published = {"name":self.name, "_rev":"1-original", "dist-tags":{"latest":"0.9.0"},
                          "versions":{"0.9.0":{"name":self.name,"version":"0.9.0"}}}
        self.staged = self.meta = self.download = self.tar = None

    def __call__(self,base,method,path,headers,body):
        if headers.get("authorization")!="Bearer fixture-only":
            raise AssertionError(("credentials",method,path,headers))
        if method=="GET" and path in ("/"+self.key,"/"+self.key+"?write=true"):
            return Reply(self.published)
        if method=="POST" and path=="/-/stage/package/"+self.key and self.staged is None:
            self.staged=json.loads(body)
            release=self.staged["versions"]["1.0.0"]
            blob=self.staged["_attachments"][self.name+"-1.0.0.tgz"]
            self.download=base64.b64decode(blob["data"],validate=True)
            sri="sha512-"+base64.b64encode(hashlib.sha512(self.download).digest()).decode()
            shasum=hashlib.sha1(self.download).hexdigest()
            if (self.staged["name"]!=self.name or blob["length"]!=len(self.download)
                    or release["dist"]["integrity"]!=sri or release["dist"]["shasum"]!=shasum):
                raise AssertionError("attachment or digest mismatch")
            self.meta={"id":ID,"packageName":self.name,"version":"1.0.0",
                       "status":"staged","shasum":shasum,"actor":"local","actorType":"test"}
            return Reply({"stageId":ID},201)
        if method=="GET" and path=="/-/stage?page=0&perPage=100":
            items=[] if self.meta is None else [self.meta]
            return Reply({"items":items,"total":len(items)})
        stage="/-/stage/"+ID
        if self.meta:
            if method=="GET" and path==stage:
                return Reply(self.meta)
            if method=="GET" and path==stage+"/tarball":
                return Reply(self.download)
            if method=="POST" and path==stage+"/approve" and headers.get("npm-otp")=="012345":
                self.published["versions"].update(self.staged["versions"])
                self.published["dist-tags"].update(self.staged["dist-tags"])
                self.published["_rev"]="2-published"
                self.tar=urlsplit(self.staged["versions"]["1.0.0"]["dist"]["tarball"]).path
                self.meta=self.staged=None
                return Reply({"ok":True})
            if method=="DELETE" and path==stage and headers.get("npm-otp")=="012345":
                self.meta=self.staged=None
                return Reply({"ok":True})
        tags="/-/package/"+self.key+"/dist-tags"
        if method=="GET" and path==tags:
            return Reply(self.published["dist-tags"])
        if method=="PUT" and path==tags+"/next":
            self.published["dist-tags"]["next"]=json.loads(body)
            return Reply({"ok":True})
        if method=="PUT" and path=="/"+self.key:
            self.published=json.loads(body)
            self.published["_rev"]="3-edited"
            return Reply({"ok":True})
        if method=="PUT" and path=="/"+self.key+"/-rev/3-edited":
            new=json.loads(body)
            if (new["dist-tags"]!={"latest":"0.9.0"} or new["versions"]!={"0.9.0":self.published["versions"]["0.9.0"]}):
                raise AssertionError(("remaining state",new))
            self.published=new|{"_rev":"4-removed"}
            return Reply({"ok":True})
        if method=="DELETE" and self.tar and path==self.tar+"/-rev/4-removed":
            self.tar=None
            return Reply({"ok":True})
        raise AssertionError(("unexpected request",method,path))


def cycle(npm,binary,isolated_env,name):
    pkg={"name":name,"version":"1.0.0","files":["data"]}
    steps=[
        "stage publish ./source --dry-run --json",
        "stage publish ./source --json",
        "stage list --json",
        f"stage view {ID}",
        f"stage download {ID} --json",
        f"stage approve {ID} --otp=012345",
        "stage list --json",
        f"dist-tag add {name}@1.0.0 next",
        f"deprecate {name}@1.0.0 old",
        f"undeprecate {name}@1.0.0",
        f"unpublish {name}@1.0.0 --dry-run",
        f"unpublish {name}@1.0.0",
        f"dist-tag ls {name}",
        "stage publish ./source --json",
        f"stage reject {ID} --otp=012345",
        "stage list --json",
    ]
    state=Packages(name)
    expected=[]
    filename=name.removeprefix("@").replace("/","-")+"-1.0.0-"+ID+".tgz"
    with Registry(state,accept_order=True) as server,tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        root=Path(tmp)/"fixture"
        case=Case("",files={"project/source/package.json":json.dumps(pkg),"project/source/data":bytes(range(256)),
                            "home/.npmrc":server.url.removeprefix("http:")+":_authToken=fixture-only\n"})
        for mode in range(4):
            state.reset()
            root.mkdir()
            cwd,env=fixture(case,root,isolated_env)
            env.update(server.env())
            known=set()
            for i,cmd in enumerate(steps):
                server.requests.clear()
                args=shlex.split(cmd)+["--ignore-scripts"]
                use_lean=mode if mode<2 else (mode+i)%2
                tool=[binary] if use_lean else reference_command(npm,args)
                start=time.time_ns()//1_000_000
                result=subprocess.run(guard([server.server.server_port],[*tool,*args]),cwd=cwd,env=env,
                                      capture_output=True,timeout=40)
                end=time.time_ns()//1_000_000
                raw=BIN.parent/"stage-cycle-raw"/f"{name.replace('/','-')}-{mode}-{i}"
                files=normalize_cache(snapshot(root),raw,start,end,known,pacote=True)
                now=(result.returncode,result.stdout,result.stderr,files,list(server.requests))
                if result.returncode:
                    raise AssertionError((name,mode,i,cmd,result))
                if i==4 and (cwd/filename).read_bytes()!=state.download:
                    raise AssertionError("stage download did not preserve the attachment")
                if i in (0,10) and any(m!="GET" for m,*_ in server.requests):
                    raise AssertionError("dry-run changed the registry")
                if i in (2,6,15) and json.loads(result.stdout)!=([state.meta] if i==2 else []):
                    raise AssertionError(("stage list",cmd,result))
                if mode==0:
                    expected.append(now)
                else:
                    compare_results(f"stage {name} mode {mode} step {i} {cmd}",expected[i],now)
            if state.tar or state.staged or state.meta or list(state.published["versions"])!=["0.9.0"]:
                raise AssertionError("incomplete staging transaction")
            shutil.rmtree(root)
    return len(steps)*4


def check_stage_cycle(npm,binary,isolated_env):
    with ThreadPoolExecutor(max_workers=2) as pool:
        total=sum(pool.map(lambda name:cycle(npm,binary,isolated_env,name),("p","@s/p")))
    print(f"Stage cycle: {total} steps match across publish, inspect, download, approve, edit, unpublish and reject.")
