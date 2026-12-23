import Vnpm.Api.ArbDecision
import Vnpm.Lifecycle.AllowScripts

namespace Vnpm.Api.ArbScriptPolicy
open ArbDecision Lifecycle Package

def eligibility := anyOf [["outside","present","object"]]
def candidate := anyOf [["registry","identity","name"]]
def localPath := anyOf [["saved"],["fetched"],["absolute"]]
def remote := anyOf [["fetched"],["saved"]]

def rules : Json := .obj [
  ("eligibility",eligibility.encode id Json.bool), ("candidate",candidate.encode id Json.bool),
  ("local",localPath.encode id Json.bool), ("remote",remote.encode id Json.bool)]

/-- A null here instructs the caller to return its original fail-closed
    value. The public matches helper exposes an omitted argument too. -/
def compare (constraint : Spec.Constraint) (spec : String) (version : Option String) : Json :=
  let accept := ScriptIdentity.accepts constraint spec version
  if accept false then .bool true else if accept true then .null else .bool false

def registry (key : String) (version : Option String) : Json := Id.run do
  let .ok parsed := Spec.parse ⟨"/","/"⟩ key | return .bool false
  let .registry c := parsed.source | return .bool false
  return compare c (SemVer.trim parsed.request.rawSpec) version

def repository (key actual : String) (deny : Bool) : Bool := Id.run do
  let .ok parsed := Spec.parse ⟨"/","/"⟩ key | return false
  let .git repo := parsed.source | return false
  return ScriptIdentity.gitMatch actual {repo with save := parsed.request.rawSpec} deny

def decideMatches (found : List Bool) : Option Bool :=
  if found.contains false then some false
  else if found.contains true then some true
  else none

def suggestions (localKey : Option String) (values : List String) : List String :=
  localKey.toList ++ values.map ScriptIdentity.withoutAuth ++ values

def boolean : Json → Option Bool
  | .bool value => some value
  | _ => none

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "registry",.str key,.str version] => .ok (registry key (some version))
  | .arr [.str "registry",.str key,.null] => .ok (registry key none)
  | .arr [.str "git",.str key,.str actual,.bool deny] => .ok (.bool (repository key actual deny))
  | .arr [.str "verdict",.arr outcomes] => do
    let some hits := outcomes.mapM boolean | throw invalid
    return ((decideMatches hits).map Json.bool).getD .null
  | .arr [.str "suggest",localKey,.arr values] => do
    unless (localKey matches .null) || localKey.string?.isSome do throw invalid
    let some raw := values.mapM Json.string? | throw invalid
    return .arr ((suggestions localKey.string? raw).map Json.str)
  | .arr [.str "safe",.str base,.str home,.str key] =>
    .ok (.bool (ScriptIdentity.safeKey ⟨base,home⟩ key))
  | _ => .error invalid

end Vnpm.Api.ArbScriptPolicy
