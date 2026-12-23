import Vnpm.Api.ArbDecision
import Vnpm.Package.Normalize

namespace Vnpm.Api.ArbNodeData
open ArbDecision

/-- Synchronous package-json steps. A field not mentioned by this
    protocol must stay on the original object, including private keys. -/
def identify := anyOf [["name","version"]]
def migrate := anyOf [["absent","old"]]
def bundle : Tree String String :=
  .ask "none" (.leaf "empty") (
    .ask "all" (.leaf "dependencies") (
      requireAll ["value","object"] (.ask "array" (.leaf "keep") (.leaf "keys"))
        (.ask "present" (.leaf "delete") (.leaf "keep"))))
def overrides := anyOf [["missing"],["present","object","plain","populated"]]
def optional := anyOf [["deps","optional","object"]]
def scripts : Tree String String :=
  .ask "missing" (.leaf "keep") (.ask "object" (.leaf "filter") (.leaf "delete"))
def funding := anyOf [["value","string"]]

def source : Tree String String :=
  .ask "given" (.leaf "source") (requireAll ["present","object"] (.leaf "pkg") (.leaf "empty"))
def attach := anyOf [["path","rootReal","rootPath"]]
def allowed := anyOf [["named"],["path","systemRoot"]]
def resolved := requireAll ["value"] (anyOf [["other"],["unknown"]]) (.leaf false)
def overrideMode : Tree String String :=
  .ask "explicit" (.leaf "given") (requireAll ["load","entries"] (.leaf "load") (.leaf "none"))

def flags (dummy : Bool) : List String :=
  if dummy then ["dummy","dev","optional","devOptional","peer","extraneous"]
  else ["dev","optional","devOptional","peer","extraneous","dummy"]

def rules : Json := .obj [
  ("attach",attach.encode id Json.bool), ("identify",identify.encode id Json.bool), ("migrate",migrate.encode id Json.bool),
  ("bundle",bundle.encode id Json.str), ("overrides",overrides.encode id Json.bool),
  ("optional",optional.encode id Json.bool), ("scripts",scripts.encode id Json.str),
  ("funding",funding.encode id Json.bool), ("source",source.encode id Json.str),
  ("allowed",allowed.encode id Json.bool), ("resolved",resolved.encode id Json.bool),
  ("overrideMode",overrideMode.encode id Json.str),
  ("dummy",.arr ((flags true).map Json.str)), ("regular",.arr ((flags false).map Json.str)),
  ("missingName",.str "could not detect node name from path or package")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbNodeData
