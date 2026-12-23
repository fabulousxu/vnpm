import Vnpm.Api.ArbIsolatedGraph
import Vnpm.Api.ArbIdealBuild

namespace Vnpm.Api.ArbReifyNode
open ArbDecision

/-- A supplied resolution which cannot be interpreted is not a request
    to try the registry by version. Only a missing one permits that. -/
def selection : Tree String String :=
  .ask "specified" (.ask "resolved" (.leaf "resolved") (.leaf "damaged"))
    (requireAll ["name","version"] (.leaf "package") (.leaf "damaged"))

def directory := anyOf [["exists","nonDirectory"]]
def warning := String.intercalate "\n" [
  "invalid or damaged lockfile detected",
  "please re-try this operation once it completes",
  "so that the damage can be corrected, or perform",
  "a fresh install with no lockfile if the problem persists."]

def rules : Json := .obj [
  ("select",selection.encode id Json.str),
  ("root",ArbIsolatedGraph.rootDep.encode id Json.bool),
  ("registry",ArbIdealBuild.rules.get "registry"),
  ("allow",ArbIdealBuild.rules.get "allow"), ("keep",ArbIdealBuild.rules.get "keep"),
  ("directory",directory.encode id Json.bool), ("tracker",.str "reify"),
  ("warning",.str warning), ("unknown",.str "unrecognized node in tree"),
  ("debug",.str "unpacking into a non-directory"), ("message",.str "ENOTDIR: not a directory"),
  ("code",.str "ENOTDIR")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "spec",.str name,.str source] => .ok (.str (name ++ "@" ++ source))
  | .arr [.str "timer",.str location] => .ok (.str ("reifyNode:" ++ location))
  | .arr [.str "deprecated",.str pkg,.str message] => .ok (.str (pkg ++ ": " ++ message))
  | _ => .error invalid

end Vnpm.Api.ArbReifyNode
