"""query-selector-all.js :vuln filters, request boundaries, and audit completion."""

from concurrent.futures import ThreadPoolExecutor
import gzip
from itertools import product
import json
import re

from check_audit_cli import advisory, BULK
from check_cli import Case, check_cases
from check_completion import candidate
from check_ls import files
from check_outdated import root, route, workspaces
from check_registry_cli import check_registry_cases, pair
from mock_registry import Reply


def answer(data=None):
    def send(url,method,path,headers,body):
        if method=="GET":
            return route(url,method,path,headers,body)
        if method!="POST" or path!=BULK or not isinstance(json.loads(gzip.decompress(body)),dict):
            raise AssertionError((method,path,body))
        if data is not None:
            return data
        return Reply({"p":[advisory(1,"1","high",cwe=["CWE-123","CWE-42"]),
                           advisory(2,"<2","low",cwe=["CWE-42"]),advisory(3,">=2","critical",cwe=[])]})
    return send


def fixture(selector,data=None,files=None,flags=()):
    return Case(["query",selector,*flags],files=files or root(),env={"UV_THREADPOOL_SIZE":"1"}),answer(data)


def upstream(npm):
    source=(npm/"workspaces/arborist/test/query-selector-all.js").read_text()
    selectors=[q for q in re.findall(r"^    \['([^']*)',",source,re.M) if ":vuln" in q]
    if len(selectors)!=7:
        raise AssertionError("check upstream :vuln examples")
    docs={"foo":[{"id":"test-vuln","vulnerable_versions":"*","severity":"high","cwe":[]}],
          "sive":[{"id":"test-vuln","vulnerable_versions":"*","severity":"low","cwe":["CWE-123"]}],
          "moo":[{"id":"test-vuln","vulnerable_versions":"<1.0.0"}]}
    names={"foo":"2.2.2","moo":"3.0.0","sive":"1.0.0"}
    install={"":{"name":"app","dependencies":names}}
    install.update({"node_modules/"+k:{"name":k,"version":v} for k,v in names.items()})
    for sel in selectors:
        yield fixture(sel,Reply(docs),files(install))


def filters():
    for sel in [":vuln",":vuln()",":vuln([severity])",":vuln([severity=high])",
                ":vuln([severity=low][severity=high])",':vuln([severity="low"])',
                ":vuln([severity=critical])",":vuln([severity=low],[severity=high])",
                ":vuln([cwe])",":vuln([cwe=123])",":vuln([cwe=42])",":vuln([cwe=0])",
                ":vuln([cwe=42][cwe=123])",":vuln([cwe=123][severity=low])",
                ":vuln([cwe=123],[severity=low])",":vuln([cwe=42],[severity=critical])",
                ":vuln([severity=low][cwe])",":vuln([cwe][cwe=0])",
                ":vuln([severity=low], [cwe=123])",":vuln([severity=HIGH i])",
                "#absent:vuln",":root > :vuln",":vuln:deduped",":vuln():not(:vuln([cwe=42]))",
                ":vuln:vuln([severity=low])",":vuln([severity=low]),:vuln([severity=high])",
                ":vuln:is(:vuln)",":is(:vuln):vuln",":not(:vuln),:vuln",":has(:vuln)",
                ":has(:scope > :vuln)",":vuln, :root",":root:vuln,#p:vuln",":vuln([severity=low]),#p",
                ":outdated:vuln",":vuln:outdated",":outdated, :vuln",":semver():vuln"]:
        for current in ["1.0.0","2.0.0","3.0.0-beta.4","1.1.0-alpha","invalid"]:
            yield fixture(sel,files=root(version=current))
    for sub in ["cwe","*","[bad]","[cwe~=1]","[severity^=hi]","[severity=high] [cwe]",
                "a=b","[cwe],#a","[cwe!=3]"]:
        for outer in [":vuln({})",":not(:vuln({}))","#missing:vuln({})"]:
            yield fixture(outer.format(sub))


def inventory():
    nested={"":{"name":"app","dependencies":{"p":"1","q":"2"}},
            "node_modules/p":{"name":"p","version":"1.0.0","dependencies":{"p":"^2"}},
            "node_modules/p/node_modules/p":{"name":"p","version":"2.0.0"},
            "node_modules/q":{"name":"q","version":"2.1.0","private":True}}
    for sel in [":vuln","#p:vuln",":root:vuln",":root > :vuln",":has(:vuln)",":not(:vuln)",
                ":private:vuln",":vuln:outdated",":vuln([severity=critical])",":vuln:is(:vuln)",
                "#p:vuln,#q:vuln",":missing:vuln",":vuln:missing"]:
        yield fixture(sel,files=files(nested))
        yield fixture(sel,files={"project/package-lock.json":json.dumps({"lockfileVersion":3,"packages":nested})},
                      flags=["--package-lock-only"])
        for data in [root("1",None),root("npm:q@1",name="q"),root("npm:p@1",key="alias",name="p"),
                     files({"":{"name":"p","version":"1.0.0"},"node_modules/p":{"name":"p","version":"2.0.0"}}),
                     files({"":{"dependencies":{"p":"*"}},"node_modules/p":{"name":"p","private":True}})]:
            yield fixture(sel,files=data)
    for sel,flags in product(["#p:vuln",":scope > #p:vuln",":vuln",":workspace:vuln",":link:vuln"],
                  [[],["-w","aa"],["--workspaces"],["-w","@org/b","--include-workspace-root"]]):
        c=workspaces(["query",sel,*flags,"--maxsockets=1"])
        c.env["UV_THREADPOOL_SIZE"]="1"
        yield c,answer()


def subjects():
    # Check that every newly constructed result keeps its own queryContext.
    for selector in [":missing:vuln, :missing", ":missing, :missing:vuln",
                     ":missing:vuln, :missing:vuln([severity=critical])", ":missing:has(:vuln), :missing",
                     ":missing:not(:vuln), :missing", ":missing:vuln:missing", ":missing:has(:vuln):missing",
                     ":missing:has(:missing:vuln)", ":missing:has(:scope:vuln)", ":missing:vuln:not(:missing)",
                     ":missing:type(registry):outdated", ":is(:missing):outdated", ":missing:type(registry):vuln",
                     ":is(:missing):vuln", ":missing:has(:vuln):vuln", ":missing:has(:missing:vuln):has(:missing)",
                     ":missing:has(:vuln:missing)"]:
        yield fixture(selector, files=root("1", None))
    for local in ({"workspaces": ["pkg/*"]}, {"dependencies": {"p": "file:pkg/p"}}):
        data = files({"": {"name": "app", "version": "1.0.0", **local},
                      "pkg/p": {"name": "p", "version": "1.0.0"}})
        for selector in [":link", ":link:vuln", ":link:outdated", ":type(directory):vuln", ":type(directory):outdated",
                         ":vuln, :link", ":outdated, :link", "#p:vuln, :link", ":link:vuln,#p", ":link:outdated,#p",
                         "#p:outdated, :link", ":link:has(:vuln)", ":link:has(:outdated)", ":scope > :link:vuln",
                         ":scope > :link:outdated", ":root:has(:link:outdated)", ":link:private", ":scope > #p:vuln",
                         ":scope > #p:outdated", ":workspace:vuln", ":workspace:outdated"]:
            yield Case(["query", selector], files=data, env={"UV_THREADPOOL_SIZE": "1"},
                       links={"project/node_modules/p": "../pkg/p"}), answer()


def errors():
    for flags in [[],["--silent"],["--color=always"],["--json"]]:
        for data in [{},{"p":{}},{"p":[{}]},{"p":[None]},{"p":[{"vulnerable_versions":None}]},
                     {"p":[{"vulnerable_versions":123}]},{"p":[{"vulnerable_versions":"bad range"}]},
                     {"p":[{"vulnerable_versions":"1"}]},{"p":[{"vulnerable_versions":"1","cwe":None}]},
                     {"p":[{"vulnerable_versions":"1","cwe":"CWE-123"}]}]:
            for sel in [":vuln",":vuln([cwe])",":vuln([cwe=123])"]:
                yield fixture(sel,Reply(data),flags=flags)
        for failure in [Reply(b"bad"),Reply({},headers={"npm-notice":"hello","cache-control":"no-store"})]+[
                Reply({"error":"gone"},status) for status in (400,401,403,404,429,500)]:
            for sel in [":vuln",":semver():vuln","#absent:vuln"]:
                yield fixture(sel,failure,flags=flags)
        for extra in ["--expect-result-count=2","--expect-results=false","--no-audit","--dry-run"]:
            yield fixture(":vuln",flags=flags+[extra])


def cases(npm):
    return [*upstream(npm),*filters(),*inventory(),*subjects(),*errors()]


def policy(npm,binary,isolated_env):
    count=0
    for flags,sel in product([[],["--silent"],["--color=always"],["--json"]],
                             [":vuln",":vuln([cwe])",":vuln([severity=high])"]):
        case=fixture(sel,flags=[*flags,"--offline"])
        a,b=pair("query_vuln",(f"guard-{count}",case),npm,binary,isolated_env)
        if (a[0]!=0 or len(a[4])!=1 or a[4][0][:2]!=("POST",BULK) or
            json.loads(gzip.decompress(a[4][0][3]))!={"p":["1.0.0"]} or
            b[0]!=1 or b[4] or json.loads(b[1])["error"]["code"]!="ENOTCACHED" or b[3]!=a[3]):
            raise AssertionError((a,b))
        count+=1
        def redirect(url,method,path,headers,body):
            if path==BULK:
                return Reply({},307,{"location":url+"second"})
            if path=="/second":
                return Reply({})
            raise AssertionError(path)
        c,_=fixture(sel,flags=flags)
        a,b=pair("query_vuln",(f"guard-{count}",(c,redirect)),npm,binary,isolated_env)
        if (a[0]!=0 or [r[1] for r in a[4]]!=[BULK,"/second"] or a[4][0][3]!=a[4][1][3] or
            b[0]!=1 or b[4]!=a[4][:1] or json.loads(b[1])["error"]["code"]!="EUNSAFEREDIRECT" or b[3]!=a[3]):
            raise AssertionError((a,b))
        count+=1
    print(f"Query advisories: {count} offline and redirect differences verified.")


def completions():
    # lib/commands/audit.js throws for invalid words. The shell provider
    # handles that rejection internally and prints no suggestions.
    for cmd,word,fish in product(["audit","audit fix","audit signatures","audit unknown","audit fix arg"],
                                 ["","f","s","si","none","--audit-"],[True,False]):
        yield candidate(["npm",*cmd.split(),word],fish=fish)


def check_query_vuln(npm,binary,isolated_env):
    check_registry_cases("query_vuln",cases(npm),npm,binary,isolated_env)
    check_cases("Audit completion",list(completions()),npm,binary,isolated_env)
    policy(npm,binary,isolated_env)
