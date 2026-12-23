import Vnpm.Api.ArbDecision
import Vnpm.Api.ExecPolicy

namespace Vnpm.Api.ArbScriptIdentity
open ArbDecision Lifecycle

def insert := anyOf [["text","present","fresh"]]
def fallback := anyOf [["absent","outside","links","iterable"]]
def delegate := anyOf [["unknown","store","empty"]]
def consensus := anyOf [["registry","named","agrees"]]

def identity : Tree String String :=
  requireAll ["alias","target","targetRegistry"] (.leaf "alias")
    (.ask "registry" (.leaf "direct") (.leaf "next"))
def registry : Tree String Bool :=
  .ask "explicit" (.ask "positive" (.leaf true)
    (anyOf [["store","empty","links","all"]]))
    (.ask "missing" (anyOf [["version"]]) (anyOf [["archive"]]))

def rules : Json := .obj [
  ("insert",insert.encode id Json.bool), ("fallback",fallback.encode id Json.bool),
  ("delegate",delegate.encode id Json.bool), ("consensus",consensus.encode id Json.bool),
  ("identity",identity.encode id Json.str), ("registry",registry.encode id Json.bool)]

def inStore (roots paths : List String) : Bool :=
  roots.any fun root =>
    let dir := Config.Path.absolute root "node_modules/.store" ++ "/"
    paths.any (·.startsWith dir)

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "store",.arr roots,.arr paths] => do
    let some dirs := roots.mapM Json.string? | throw invalid
    let some candidates := paths.mapM Json.string? | throw invalid
    return .bool (inStore dirs candidates)
  | .arr [.str "archive",.str url] => .ok (.bool (ExecPolicy.tarShape url))
  | .arr [.str "exact",.str value] => .ok (.bool (ScriptIdentity.exact value))
  | _ => .error invalid

end Vnpm.Api.ArbScriptIdentity
