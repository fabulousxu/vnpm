"""Global npm preservation from test/lib/utils/reify-finish.js, using a private installation."""

from concurrent.futures import ThreadPoolExecutor
from itertools import product
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile

from check_cli import fixture, snapshot, worker_count
from check_install_global import LIB, local, occupied, sample
from check_reify import install, pair
from reference import export_reference
from test_ports import guard


RC = LIB+"npm/npmrc"


def cases():
    prior = [{}, occupied(sample("other")), {**occupied(sample("npm")),RC:"old\n"}]
    for name, old, command in product(("npm","p"),prior,[
            "i -g ./p.tgz", "i ./p -g", "i -g .", "i ./p --install-links -g",
            "i ./p.tgz --dry-run -g", "i ./p --dry-run -g", "i -g", "rm npm -g",
            "rm other -g", "rm other --dry-run -g", "link", "link ./p", "i ./p.tgz",
            "i ./p.tgz --location=global", "i ./p.tgz --no-save -g",
            "i ./p.tgz --package-lock-only -g", "i ./p.tgz --global --prefix=../explicit",
            "rm npm -g --dry-run", "i ./p.tgz --dry-run -g --force"]):
        yield install(command,{**local(sample(name)),**old})
    data = local(sample("npm"))
    for cmd in ("i ./p.tgz -g","i -g ./p","link"):
        yield install(cmd,{**data,"home/.npmrc":"tag=user\n","prefix/npmrc":"tag=global\n",
                           "project/.npmrc":"tag=project\n"})


def safety(app, isolated_env):
    count = 0
    for command,loc in (("i ./p -g","project/p/npmrc"),("i ./p.tgz -g --dry-run",RC),
                        ("link","project/npmrc")):
        for attack in ("symlink","hardlink","directory"):
            with tempfile.TemporaryDirectory(dir=app.parent) as tmp:
                root = Path(tmp)
                data = {**local(sample("npm")),**occupied(sample("npm")),"home/keep":"untouched"}
                case = install(command,data)
                cwd,env = fixture(case,root,isolated_env)
                target = root/loc
                source = root/"home/keep"
                if attack == "symlink":
                    target.symlink_to(source)
                elif attack == "hardlink":
                    os.link(source,target)
                else:
                    target.mkdir()
                before = snapshot(root)
                p = subprocess.run(guard([], [app/"bin/vnpm", *shlex.split(case.args)]),cwd=cwd,env=env,
                                   timeout=40,capture_output=True)
                if (p.returncode != 1 or json.loads(p.stdout)["error"]["code"] != "EINSTALL" or
                        b"Refusing to write builtin npmrc" not in p.stderr):
                    raise AssertionError((command,attack,p))
                after = snapshot(root)
                for name in (loc,"home/keep"):
                    if after[name] != before[name]:
                        raise AssertionError((command,attack,name,before[name],after[name]))
                if attack == "hardlink" and not source.samefile(target):
                    raise AssertionError("unexpected hardlink replacement")
                count += 1
    # The previous global slot may be a link even though a dry run's
    # ideal graph has a new directory or a link to another project.
    for src in ("./p.tgz","./p"):
        with tempfile.TemporaryDirectory(dir=app.parent) as tmp:
            root = Path(tmp)
            files = {**local(sample("npm")), "home/other/package.json":json.dumps(sample("npm")),
                     "home/other/npmrc":"unrelated"}
            case = install("i -g "+src+" --dry-run",files,links={LIB+"npm":"../../../home/other"})
            cwd, env = fixture(case,root,isolated_env)
            before = snapshot(root)
            p = subprocess.run(guard([], [app/"bin/vnpm",*shlex.split(case.args)]),cwd=cwd,
                               env=env,capture_output=True,timeout=40)
            assert p.returncode == 1 and b"Refusing to write builtin npmrc" in p.stderr, p
            after = snapshot(root)
            for key in ("home/other/npmrc","home/other/package.json",LIB+"npm"):
                assert before[key] == after[key], key
            assert not (root/"project/p/npmrc").exists()
            count += 1
    return count


def check_builtin(npm, binary, isolated_env):
    # No other concurrent test shares this private builtin npmrc.
    with tempfile.TemporaryDirectory(dir=npm.parent) as tmp:
        app = Path(tmp)/"installation"
        export_reference(app)
        shutil.copy2(binary,app/"bin/vnpm")
        rc = app/"npmrc"
        n = 0
        with ThreadPoolExecutor(worker_count()) as pool:
            def compare(row):
                index,case = row
                a,b = pair(app,app/"bin/vnpm",isolated_env,case,f"builtin-{index}")
                if a != b:
                    raise AssertionError((index,case.args,a[:3],b[:3],[
                        (k,a[3].get(k),b[3].get(k)) for k in sorted(a[3].keys() | b[3].keys())
                        if a[3].get(k) != b[3].get(k)]))

            for value in ("  ; builtin\ntag = next \n", "", "; comment only\n", "tag=\n",
                          "tag=${HOME}\n", "user-agent=one\nuser-agent=two\n",
                          "fetch-retries=1\nunicode=false\n",
                          "//scope.invalid/:_authToken=${FICTIVE}\n",
                          "noproxy[]=one\nnoproxy[]=two\n", None, "directory"):
                if rc.is_file():
                    rc.unlink()
                if value == "directory":
                    rc.mkdir()
                elif value is not None:
                    rc.write_text(value)
                samples = list(cases())
                if n:
                    samples = [install(cmd,local(sample("npm")))
                               for cmd in ("i -g ./p.tgz","i ./p -g","link","i ./p.tgz")]
                list(pool.map(compare,enumerate(samples,n)))
                n += len(samples)
        rc.rmdir()
        rc.write_text("tag=next\n")
        protected = safety(app,isolated_env)
    print(f"Builtin npmrc: {n} global, local, link and dry-run cases match, {protected} unsafe targets rejected.")
