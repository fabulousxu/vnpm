import Vnpm.Api.ArbLockMeta
import Vnpm.Graph.Location

namespace Vnpm.Api.ArbLegacyLock
open ArbDecision Graph.Location

/-- Meta records can be getter-backed in the JS API. Compile the order of
    observations as well as the selected field. -/
def dependencyField : Tree String String :=
  let ordinary := Tree.leaf "dependencies"
  let dev := Tree.ask "dev" (.ask "parentDev" ordinary (.leaf "devDependencies")) ordinary
  .ask "optional" (.ask "parentOptional" dev (.leaf "optionalDependencies")) dev

def versionSource : Tree String String :=
  let skip := Tree.leaf "skip"
  .ask "version"
    (.ask "integrity" skip
      (.ask "git" (.leaf "git") (.ask "registry" (.leaf "copy") skip))) skip

def address : Tree String String :=
  let fetch := Tree.ask "file" (.leaf "file") (.ask "fetch" (.leaf "fetch") (.leaf "skip"))
  .ask "resolved" (.ask "registry" (.leaf "copy") fetch)
    (.ask "known" (.ask "registry" (.leaf "skip") fetch) (.leaf "skip"))

def infer : Tree String String :=
  let archive := Tree.leaf "archive"
  .ask "hasVersion" (.leaf "skip")
    (.ask "file" archive (.ask "remote" archive
      (.ask "alias" (.leaf "alias") (.ask "exact" (.leaf "exact") (.leaf "skip")))))

def rule (t : Tree String String) := t.encode id Json.str

def rules := Json.obj [
  ("field",rule dependencyField), ("version",rule versionSource),
  ("resolved",rule address), ("infer",rule infer),
  ("flags",ArbLockMeta.strings ["optional","dev"]),
  ("notLoaded",.str "run load() before getting or setting data")]

/-- Keep scoped names together. A node_modules directory is a separator
    only at a component boundary and only when followed by a slash. -/
def splitLocation (location : String) : List String :=
  let input := if location.startsWith "node_modules/" then "/" ++ location else location
  input.splitOn "/node_modules/"

def dropRoot : List String → List String
  | "" :: rest => rest
  | xs => xs

def pathPlan (xs : List String) : Json :=
  .obj [("name",.str (xs.getLast?.getD "")), ("path",ArbLockMeta.strings (dropRoot xs)),
        ("parent",ArbLockMeta.strings (dropRoot xs.dropLast))]

def candidates (loc name : String) := (directories loc).map (dependency · name)

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "path",.str location] => .ok (pathPlan (splitLocation location))
  | .arr [.str "child",.str loc,.str name] => .ok (.str (dependency loc name))
  | .arr [.str "resolve",.str loc,.str name] => .ok (ArbLockMeta.strings (candidates loc name))
  | _ => .error invalid

end Vnpm.Api.ArbLegacyLock
