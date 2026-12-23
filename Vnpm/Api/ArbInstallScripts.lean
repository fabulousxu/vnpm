import Vnpm.Api.ArbDecision
import Vnpm.Api.ExecPolicy
import Vnpm.Package.Normalize

namespace Vnpm.Api.ArbInstallScripts
open ArbDecision Lifecycle

def events := ["preinstall","install","postinstall"]
def native := anyOf [["noPre","noInstall","enabled"]]
def checkVersion := anyOf [["detected","version"]]
def accept : Tree String Bool :=
  .ask "missing" (.leaf false) (.ask "loaded" (anyOf [["same"]]) (.leaf true))
def hydrate := anyOf [["empty","marked"]]

def rules : Json := .obj [
  ("events",.arr (events.map Json.str)), ("prepare",.str "prepare"),
  ("native",native.encode id Json.bool), ("checkVersion",checkVersion.encode id Json.bool),
  ("accept",accept.encode id Json.bool), ("hydrate",hydrate.encode id Json.bool),
  ("build",.str "node-gyp rebuild"), ("placeholder",.str Review.placeholder)]

def plan : Json → Result
  | .null => .ok rules
  | .str resolved => .ok (.bool (!ExecPolicy.tarShape resolved))
  | .arr [.str "disk",pkg@(.obj _)] => .ok (Package.Normalize.scripts pkg)
  | _ => .error invalid

end Vnpm.Api.ArbInstallScripts
