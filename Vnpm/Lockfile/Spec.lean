import Vnpm.Package.Spec
import Vnpm.Package.Update
import Vnpm.Graph.Location

namespace Vnpm.Lockfile.Legacy

open Package Config Update

def resolveSpec (ctx : Spec.Context) (name : Option String) (spec : Json) :
    Except Spec.Error Spec.Result := do
  if truthy spec && spec.string?.isNone then throw ⟨"", "non-string spec"⟩
  let request ← Spec.request name (spec.string?.getD "")
  Spec.resolveRequest ctx request

namespace Selection

inductive Key where
  | version | origin | resolved
  deriving Repr, DecidableEq

def Key.label : Key → String
  | .version => "version"
  | .origin => "from"
  | .resolved => "resolved"

inductive Check where
  | has (key : Key) | integrity | git | registry

def Check.test (lock : Json) (current : Option Spec.Result) : Check → Bool
  | .has key => truthy (lock.get key.label)
  | .integrity => truthy (lock.get "integrity")
  | .git => current.any (·.type == "git")
  | .registry => current.any Spec.Result.registry

/-- Preserve both short-circuiting and repeated property reads when this
    decision tree is applied to mutable library objects. -/
inductive Rule where
  | keep | retry
  | read (key : Key) (next : Rule)
  | branch (check : Check) (yes no : Rule)

def last := Rule.branch (.has .resolved) (.read .resolved .keep) .retry

def fromResolved := Rule.branch (.has .resolved) last .keep

def fromRegistry := Rule.branch (.has .version) (.read .version .keep) fromResolved

def fromLegacy := Rule.branch (.has .origin)
  (.read .origin (.branch .registry fromRegistry fromResolved)) last

def program := Rule.branch (.has .version)
  (.read .version (.branch .integrity .keep (.branch .git .keep fromLegacy))) fromLegacy

def run (ctx : Spec.Context) (name : Option String) (lock : Json) (current : Option Spec.Result) :
    Rule → Except Spec.Error (Option Spec.Result)
  | .keep => .ok current
  | .retry => .ok none
  | .read key next => do
    let spec ← resolveSpec ctx name (lock.get key.label)
    run ctx name lock (some spec) next
  | .branch condition yes no =>
    if condition.test lock current then run ctx name lock current yes
    else run ctx name lock current no

end Selection

/-- An invalid legacy 'from' or 'resolved' field falls back to the version. -/
def spec? (ctx : Spec.Context) (name : Option String) (lock : Json) : Option Spec.Result :=
  match Selection.run ctx name lock none Selection.program with
  | .ok (some spec) => some spec
  | _ => (resolveSpec ctx name (lock.get "version")).toOption

def portable (path : String) := path.map fun c => if c == '\\' then '/' else c

def relative (base path : String) := portable (Path.relative base path)

def useHttps (authenticated secure : Bool) := authenticated || secure

def gitUrl (git : Spec.Git) : String :=
  match git.hosted with
  | none => git.save
  | some repo =>
    if useHttps (!repo.auth.isEmpty) (repo.scheme == "https") then repo.https
    else { repo with scheme := "ssh" }.render

inductive Format where
  | localPath | hosted | saved | raw | requested
  deriving Repr, DecidableEq

def format (kind : String) (hosted wildcard : Bool) : Format :=
  if kind == "file" || kind == "directory" then .localPath
  else if hosted then .hosted
  else if kind == "git" then .saved
  else if wildcard then .raw else .requested

def fileValue (fetch : String) (dest : Option String) :=
  "file:" ++ (dest.map (relative · fetch)).getD fetch

def normalized (spec : Spec.Result) (dest : Option String := none) : String :=
  let repo := match spec.source with | .git g => some g | _ => none
  match format spec.type (repo.any (·.hosted.isSome)) (spec.request.rawSpec == "*") with
  | .localPath => fileValue (spec.fetch?.getD "") dest
  | .hosted | .saved => (repo.map gitUrl).getD ""
  | .raw => spec.request.raw
  | .requested => spec.request.rawSpec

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
