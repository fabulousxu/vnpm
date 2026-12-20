import Vnpm.Package.Spec

namespace Tests.Spec

open Vnpm.Package Vnpm.Package.Spec

def run : IO Unit := do
  unless Name.validNew "@team/tool" && Name.validOld "Old-Pkg" && !Name.validNew "Old-Pkg" &&
      Name.validOld "http" && !Name.validNew "http" && !Name.validOld "@org/.private" do
    throw (IO.userError "new and existing name validation")
  for (raw, name, fetch, kind) in [
      ("1.2.3", some "1.2.3", "*", "range"), ("foo@next", some "foo", "next", "tag"),
      ("@team/x@01.02.03", some "@team/x", "01.02.03", "version"),
      ("^1.2.3", none, "^1.2.3", "range")] do
    let .ok request := parseRequest raw | throw (IO.userError "invalid request")
    let .ok target := registry request | throw (IO.userError "invalid registry constraint")
    unless request.name == name && request.rawSpec == fetch && target.type == kind do
      throw (IO.userError s!"incorrect request {raw}")
  let .ok req := parseRequest "@team/x@1.2.3" | throw (IO.userError "package")
  unless req.scope? == some "@team" && req.escapedName? == some "@team%2fx" &&
      (purl req "version" defaultRegistry).toOption == some "pkg:npm/%40team/x@1.2.3" &&
      (purl req "range" defaultRegistry).toOption.isNone &&
      (parseRequest ".bad@1.2.3").toOption.isNone do
    throw (IO.userError "scope, escaping or purl")
  IO.println "Package names, registry constraints and package URLs passed."
  let ctx : Context := ⟨"/w/app", "/home/test"⟩
  let .ok a := parse ctx "tool@npm:@org/dep@^2" | throw (IO.userError "alias")
  let some (dep, .range range) := a.registryTarget? | throw (IO.userError "alias target")
  unless dep.name == some "@org/dep" && range.satisfies "2.0.1" && !range.satisfies "3.0.0" do
    throw (IO.userError "alias range")
  for (raw, kind, save, fetch) in [
      ("file:../lib", "directory", "file:../lib", some "/w/lib"),
      ("~/pkg.tgz", "file", "file:~/pkg.tgz", some "/home/test/pkg.tgz"),
      ("a/b#dev", "git", "github:a/b#dev", none),
      ("git://host/a/../lib#main", "git", "git://host/a/../lib#main", some "git://host/lib"),
      ("https://a.test/x.tgz", "remote", "https://a.test/x.tgz", some "https://a.test/x.tgz")] do
    let .ok r := parse ctx raw | throw (IO.userError s!"spec {raw}")
    unless r.type == kind && r.save? == some save && r.fetch? == fetch && !r.registry do
      throw (IO.userError s!"spec locations {raw}")
  for raw in ["npm:npm:foo", "npm:./pkg", "npm:^2", "foo/bar#main::semver:2",
              "git://example.test/a#path:one::path:two", "workspace:*", "https://"] do
    if (parse ctx raw).toOption.isSome then throw (IO.userError s!"accepted {raw}")
  IO.println "Dependency aliases, local packages, git and remote specs passed."

end Tests.Spec
