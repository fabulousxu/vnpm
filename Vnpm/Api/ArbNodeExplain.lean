import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbNodeExplain
open ArbDecision

def locationOnly : Tree String Bool :=
  .ask "project" (.ask "source" (.leaf false) (.leaf true)) (.leaf false)

def packageLabel := anyOf [["project"],["top"]]

def invalidManifest : Tree String Bool :=
  .ask "errors" (.leaf true) (.ask "name" (.ask "version" (.leaf false) (.leaf true)) (.leaf true))

def finish : Tree String String :=
  .ask "source" (.leaf "delegate") (.ask "cycle" (.leaf "stop")
    (.ask "specified" (.leaf "one") (.leaf "all")))

def retained := anyOf [["valid"],["project"]]

def rules : Json := .obj [
  ("root",locationOnly.encode id Json.bool), ("label",packageLabel.encode id Json.bool),
  ("invalid",invalidManifest.encode id Json.bool), ("finish",finish.encode id Json.str),
  ("keep",retained.encode id Json.bool),
  ("error",.str "invalid package: lacks name and/or version")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbNodeExplain
