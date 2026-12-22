import Vnpm.Api.Protocol
import Vnpm.Lockfile.Spec

namespace Vnpm.Api.ArbLockSpec
open Lockfile.Legacy.Selection

def label : Check → String
  | .has key => key.label
  | .integrity => "integrity"
  | .git => "git"
  | .registry => "registry"

def encode : Rule → Json
  | .keep => .arr [.str "keep"]
  | .retry => .arr [.str "retry"]
  | .read key next => .arr [.str "read", .str key.label, encode next]
  | .branch condition yes no => .arr [.str "if", .str (label condition), encode yes, encode no]

def plan : Json → Result
  | .null => .ok (.arr [encode program, .str Key.version.label])
  | _ => .error invalid

end Vnpm.Api.ArbLockSpec
