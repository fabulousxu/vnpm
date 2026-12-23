import Vnpm.Api.ArbDecision
import Vnpm.Resolver.Candidate

namespace Vnpm.Api.ArbIdealCandidate
open ArbDecision

def relative := anyOf [["parent"],["current"]]
def installed := anyOf [["present","plain","file"]]
def transitive := anyOf [["directory","installed","copy"]]
def link := requireAll ["directory","direct"]
  (anyOf [["workspace"],["internal"],["noCopy"]]) (.leaf false)
def reuse := anyOf [["found","workspace","satisfied"]]
def incomplete := anyOf [["missing","registry"]]

def rules : Json := .obj [
  ("relative",relative.encode id Json.bool), ("installed",installed.encode id Json.bool),
  ("transitive",transitive.encode id Json.bool), ("link",link.encode id Json.bool),
  ("reuse",reuse.encode id Json.bool), ("incomplete",incomplete.encode id Json.bool),
  ("parent",.str "file:../"), ("current",.str "file:./"), ("file",.str "file:"),
  ("root",.str ".")]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "internal",.str root,.str base,.str raw] =>
    .ok (.bool (Resolver.Candidate.internalDir root base raw))
  | .arr [.str "rebase",.str origin,.str raw] =>
    .ok (.str ("file:" ++ Config.Path.absolute origin (raw.drop 5).toString))
  | .arr [.str "missing",.str name] =>
    .ok (.arr [.str "EINCOMPLETEMANIFEST",.str ("incomplete manifest for " ++ name ++ ", missing version")])
  | _ => .error invalid

end Vnpm.Api.ArbIdealCandidate
