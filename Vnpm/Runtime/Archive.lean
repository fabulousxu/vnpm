import Vnpm.Archive.Tar

namespace Vnpm.Runtime.Archive

/-- Bound the expanded representation before parsing in memory. The platform
    gzip decoder is trusted for byte decoding only and sees no file names. -/
def limit := 512 * 1024 * 1024

inductive Encoding where
  | raw | gzip
  deriving DecidableEq

def encoding (bytes : ByteArray) (bound : Nat) : Except String Encoding :=
  if bytes.size > bound then .error "archive exceeds input limit"
  else if bytes[0]? = some 31 ∧ bytes[1]? = some 139 then .ok .gzip
  else .ok .raw

def decoded (bound : Nat) (status : UInt32) (data : ByteArray) : Except String ByteArray :=
  if status = 1 ∨ data.size > bound then .error "archive exceeds expanded size limit"
  else if status ≠ 0 then .error "invalid gzip stream"
  else .ok data

@[extern "vnpm_inflate"]
private opaque inflate (bytes : @& ByteArray) (bound : UInt32) : IO (UInt32 × ByteArray)

/-- A caller can reduce the archive limit for a particular operation. -/
def gunzip (bytes : ByteArray) (bound : Nat := limit) : IO (Except String ByteArray) := do
  let cap := min bound limit
  match encoding bytes cap with
  | .error e => return .error e
  | .ok .raw => return .ok bytes
  | .ok .gzip =>
    let (status, data) ← inflate bytes cap.toUInt32
    return decoded cap status data

def read (bytes : ByteArray) (bound : Nat := limit) : IO (Except String (Array Vnpm.Archive.Entry)) := do
  return (← gunzip bytes bound).bind Vnpm.Archive.Tar.read

def manifest (bytes : ByteArray) : IO (Except String Json) := do
  return (← read bytes).bind Vnpm.Archive.Tar.manifest

end Vnpm.Runtime.Archive
