import Vnpm.Api.Wire
import Vnpm.Install.BinLinks

namespace Vnpm.Api.ArbBinFile
open Install.BinLinks

def blocked : Error := { code := "EUNSAFEBIN", message := "Unsupported package executable" }

/-- Latin-1 is a lossless one-character-per-byte carrier for the first
    2048 bytes. Reject all values outside that alphabet. -/
def headerBytes (text : String) : Option ByteArray := do
  guard (text.length ≤ 2048 && text.toList.all (fun c => c.toNat < 256))
  return ⟨(text.toList.map (fun c => c.toNat.toUInt8)).toArray⟩

def inspect (current mask : Nat) (head : ByteArray) : Json :=
  .arr [.num (mode current mask), .bool (windows head)]

def repairBody (body : ByteArray) : Wire.Reply :=
  if windows body then .ok {metadata := .null, body := repair body}
  else .error invalid

def permitted (path : String) : Bool :=
  safe path && !["package.json","package-lock.json","npm-shrinkwrap.json","yarn.lock",
    ".npmrc","node_modules/.package-lock.json"].contains path

def plan : Json → Result
  | .arr [.str "path",.str path] => if permitted path then .ok (.str path) else .error blocked
  | .arr [.num ⟨.ofNat current,0⟩,.num ⟨.ofNat mask,0⟩,.str text] => do
    if current >= 512 || mask >= 512 then throw invalid
    let some head := headerBytes text | throw invalid
    return inspect current mask head
  | _ => .error invalid

end Vnpm.Api.ArbBinFile
