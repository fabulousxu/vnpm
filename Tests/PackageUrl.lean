import Lean.Data.Json
import Vnpm.Package.Url

namespace Tests.PackageUrl

open Vnpm Package.Url

def probe (raw : String) : Lean.Json := Id.run do
  let .ok pkg := Json.parse raw | return .null
  let check := fun (page : Page) => match resolve page "./package" pkg with
    | .ok url => Lean.toJson [title page pkg,url]
    | .error e => Lean.toJson [e.message,e.pkgid]
  return .arr #[check .bugs,check .docs,check .repo]

def run : IO Unit := do
  let pkg := Json.obj [("name",.str "@o/demo"),("repository",.str "git+https://github.com/npm/demo.git#ref")]
  let check := fun (page : Page) doc expected => do
    let .ok url := resolve page "." doc | throw (IO.userError "missing URL")
    unless url == expected do throw (IO.userError (page.name ++ " expected " ++ expected ++ ", got " ++ url))
  check .docs pkg "https://github.com/npm/demo/tree/ref#readme"
  check .bugs pkg "https://github.com/npm/demo/issues"
  check .repo pkg "https://github.com/npm/demo/tree/ref"
  let contact := Json.obj [("email",.str "user@example.test")]
  check .bugs (pkg.set "bugs" contact) "mailto:user@example.test"
  check .bugs (pkg.set "bugs" (contact.set "url" (.str "https://e.test"))) "https://e.test"
  check .docs (pkg.set "homepage" (.str "https://d.test")) "https://d.test"
  check .repo (pkg.set "repository" (.str "git+http://u:p@other.invalid:1234/r.git?q#s")) "http://other.invalid/r"
  check .docs (pkg.erase "repository") "https://www.npmjs.com/package/@o/demo"
  let .error err := resolve .repo "./no" (pkg.erase "repository") | throw (IO.userError "repository required")
  unless err.pkgid == "./no" do throw (IO.userError "repository pkgid")
  let select := fun _ => (throw (IO.userError "unexpected workspace selection") : IO (List String))
  unless (← requests ["a","b","a"] true select) == ["a","b","a"] && (← requests [] false select) == ["."] do
    throw (IO.userError "package requests")
  IO.println "Package URL selection, contact precedence and workspace defaults passed."

end Tests.PackageUrl
