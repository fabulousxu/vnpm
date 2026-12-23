import Vnpm.Api.ArbDecision
import Vnpm.Package.Dependencies

namespace Vnpm.Api.ArbDependencies
open Package.Dependencies ArbDecision

def tag : SaveType → String
  | .dev => "dev"
  | .optional => "optional"
  | .prod => "prod"
  | .peer => "peer"
  | .peerOptional => "peerOptional"

def priority : List SaveType := [.dev,.optional,.prod,.peerOptional,.peer]

def filterPeer : Tree String Bool :=
  .ask "peerOptional" (.ask "hasMeta"
    (.ask "optional" (.leaf false) (.leaf true)) (.leaf true)) (.leaf false)

def assign : Tree String Bool :=
  .ask "wildcard" (.ask "defined" (.leaf false) (.leaf true)) (.leaf true)

def edits (k : SaveType) : Json := .obj [
  ("drop", .arr ((incompatible k).map fun old => .str old.field)),
  ("replace",.str k.field), ("mirror",.bool (k == .optional)),
  ("peer",.bool k.isPeer), ("optional",.bool (k == .peerOptional)),
  ("bundle",.bool (!k.isPeer))]

def rules : Json := .obj [
  ("rows", .arr (priority.map fun k => .arr [.str (tag k),.str k.field,edits k])),
  ("default", .str (tag .prod)), ("peer",.str (tag .peer)), ("maybe",.str (tag .peerOptional)),
  ("unknown",((edits .peer).set "peer" (.bool false)).set "bundle" (.bool true)),
  ("infer", filterPeer.encode id Json.bool),
  ("assign",assign.encode id Json.bool)]

def plan : Json → Result
  | .null => .ok rules
  | .arr [.str "warning",.str old,.str next,.str name] =>
    .ok (.str (replacement old next name))
  | _ => .error invalid

end Vnpm.Api.ArbDependencies
