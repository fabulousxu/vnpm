import Vnpm.Api.Protocol
import Vnpm.Exec.Lease

namespace Vnpm.Api.ExecLock

open Exec.Lease

def observe : Json → Option Observation
  | .arr [.str dev,.str ino,.str raw,.bool precise] => do
    if precise && (dev.isEmpty || ino.isEmpty) then none
    else return ⟨dev,ino,← raw.toInt?,precise⟩
  | _ => none

def check : Json → Result
  | .arr [.bool active,prev,curr] => do
    let some p := observe prev | throw invalid
    let some c := observe curr | throw invalid
    return .bool (renew active p c)
  | _ => .error invalid

def initial : Json → Result
  | .null => .ok (.arr [.num first,.num 1000])
  | _ => .error invalid

def inspect : Json → Result
  | .arr [.str now,.str delay,raw] => do
    let some t := now.toInt? | throw invalid
    let some ms := delay.toNat? | throw invalid
    if ms < first || ms > 5000 then throw invalid
    let some obs := observe raw | throw invalid
    return .arr [.bool (expired t obs.stamp),.num (next ms)]
  | _ => .error invalid

end Vnpm.Api.ExecLock
