import Vnpm.Package.Spec
import Vnpm.Package.Update
import Vnpm.Graph.Location

namespace Vnpm.Lockfile.Legacy

open Package Config Update

private def resolveSpec (ctx : Spec.Context) (name : Option String) (spec : Json) :
    Except Spec.Error Spec.Result := do
  if truthy spec && spec.string?.isNone then throw ⟨"", "non-string spec"⟩
  let request ← Spec.request name (spec.string?.getD "")
  Spec.resolveRequest ctx request

private def choose (ctx : Spec.Context) (name : Option String) (lock : Json) :
    Except Spec.Error Spec.Result := do
  let version := lock.get "version"
  if truthy version then
    let spec ← resolveSpec ctx name version
    if truthy (lock.get "integrity") || spec.type == "git" then return spec
  if truthy (lock.get "from") then
    let spec ← resolveSpec ctx name (lock.get "from")
    if spec.registry && truthy version then return ← resolveSpec ctx name version
    if !truthy (lock.get "resolved") then return spec
  if truthy (lock.get "resolved") then return ← resolveSpec ctx name (lock.get "resolved")
  resolveSpec ctx name version

/-- An invalid legacy 'from' or 'resolved' field falls back to the version. -/
def spec? (ctx : Spec.Context) (name : Option String) (lock : Json) : Option Spec.Result :=
  match choose ctx name lock with
  | .ok spec => some spec
  | .error _ => (resolveSpec ctx name (lock.get "version")).toOption

def portable (path : String) := path.map fun c => if c == '\\' then '/' else c

def relative (base path : String) := portable (Path.relative base path)

def gitUrl (git : Spec.Git) : String :=
  match git.hosted with
  | none => git.save
  | some repo =>
    if !repo.auth.isEmpty || repo.scheme == "https" then repo.https
    else { repo with scheme := "ssh" }.render

def fromBase (base name : String) : Option (String × String) := do
  let parts := ((name.replace "%2F" "/").replace "%2f" "/").splitOn "/"
  let project ← parts.getLast?
  let scope := parts.dropLast.getLast?.getD ""
  guard (base.startsWith (project ++ "-") && base.endsWith ".tgz")
  let text := ((base.drop (project.length + 1)).dropEnd 4).toString
  let version ← SemVer.valid text
  return (if scope.startsWith "@" then scope ++ "/" ++ project else project, version)

def fromTgz (name tgz : String) : Option (String × String) := do
  let base ← (tgz.splitOn "/").getLast?
  guard (base.endsWith ".tgz")
  if tgz.startsWith "https:/" || tgz.startsWith "http:/" then
    let path := (tgz.takeWhile (fun c => c != '?' && c != '#')).toString
    let parts := path.splitOn "/-/"
    if parts.getLast? == some base then
      if let some before := parts.dropLast.getLast? then return ← fromBase base before
  fromBase base name

end Vnpm.Lockfile.Legacy
