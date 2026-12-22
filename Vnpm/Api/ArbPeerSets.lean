import Vnpm.Api.ArbGather
import Vnpm.Resolver.Relations

namespace Vnpm.Api.ArbPeerSets
open Resolver.PeerGroup

def route (valid isPeer : Bool) : Json :=
  let action := match entry valid isPeer with
    | .skip => "skip"
    | .include => "include"
    | .top => "top"
  .obj [("follow",.bool (follow valid isPeer)),("entry",.str action)]

def rules : Json := .arr [route false false,route true false,route true true]

def choose (focus : Nat) (ids : List Nat) : Bool :=
  relevant (.ofList ids) focus

def plan : Json → Result
  | .null => .ok rules
  | .arr [target,.arr raw] => do
    let some focus := ArbGather.number target | throw invalid
    let some ids := raw.mapM ArbGather.number | throw invalid
    if !ArbGather.increasing 0 ids then throw invalid
    return .bool (choose focus ids)
  | _ => .error invalid

end Vnpm.Api.ArbPeerSets
