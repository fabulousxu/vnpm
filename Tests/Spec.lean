import Vnpm.Package.Spec
import Vnpm.Data.Nfkd

namespace Tests.Spec

open Vnpm.Package Vnpm.Package.Spec

def run : IO Unit := do
  unless Name.validNew "@team/tool" && Name.validOld "Old-Pkg" && !Name.validNew "Old-Pkg" &&
      Name.validOld "http" && !Name.validNew "http" && !Name.validOld "@org/.private" do
    throw (IO.userError "new and existing name validation")
  -- workspaces/arborist/test/case-insensitive-map.js
  let full := "각"
  for (original, form, key) in [
      ("é", "e\u0301", "e\u0301"), ("ⓐﬂ", "afl", "afl"),
      ("@ＦOO/Kİ", "@FOO/KI\u0307", "@foo/ki\u0307"),
      ("각", full, full), ("힣", "힣", "힣"),
      ("𐐀Σ", "𐐀Σ", "𐐨ς"), ("𝑨Σ", "AΣ", "aς"),
      ("Á\u0327", "A\u0327\u0301", "a\u0327\u0301"),
      ("\u0301\u0300\u0327B\u0315\u0300", "\u0327\u0301\u0300B\u0300\u0315",
        "\u0327\u0301\u0300b\u0300\u0315")] do
    unless Vnpm.JS.Nfkd.normalize original == form && Vnpm.JS.Nfkd.mapKey original == key do
      throw (IO.userError s!"invalid NFKD or map key for {original}")
  -- validate-npm-package-name/lib/index.js, case warnings survive URL errors.
  let capitals := "name can no longer contain capital letters"
  unless Name.warnings "async_hooKs" == ["async_hooKs is a core module name", capitals] &&
      !Name.validOld "async_hooKs" && Name.warnings "𐐀" == [capitals] &&
      Name.warnings "𐐨" == [] && Name.warnings "i\u0307" == [] &&
      Name.warnings ("İ" ++ String.ofList (List.replicate 107 '𐐨') ++ "!") ==
        ["name can no longer contain more than 214 characters", capitals,
         "name can no longer contain special characters (\"~'!()*\")"] do
    throw (IO.userError "Unicode package warnings, UTF-16 limit and order")
  let marks := String.ofList (List.replicate 8192 '\u0301')
  for (raw, expected) in [
      ("Σ", "σ"), ("İΣ", "i\u0307ς"), ("Α.Σ", "α.ς"), ("Α-Σ", "α-σ"),
      ("ΑΣ'Β", "ασ'β"), ("A" ++ marks ++ "Σ" ++ marks, "a" ++ marks ++ "ς" ++ marks),
      ("𐐀Σ" ++ marks ++ "Ⅷ", "𐐨σ" ++ marks ++ "ⅷ")] do
    unless Vnpm.JS.lower raw == expected do
      throw (IO.userError "contextual Unicode lowercase")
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
