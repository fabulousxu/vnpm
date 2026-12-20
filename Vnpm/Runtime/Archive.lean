import Vnpm.Archive.Tar

namespace Vnpm.Runtime.Archive

/-- Bound the expanded representation before parsing in memory. The platform
    gzip decoder is trusted for byte decoding only and sees no file names. -/
def limit := 512 * 1024 * 1024

def gunzip (bytes : ByteArray) (bound : Nat := limit) : IO (Except String ByteArray) := do
  if bytes.size > bound then return .error "archive exceeds input limit"
  if bytes[0]? != some 31 || bytes[1]? != some 139 then return .ok bytes
  let (sink, proc) ← (← IO.Process.spawn {
    cmd := "/usr/bin/gzip", args := #["-dc"], inheritEnv := false
    stdin := .piped, stdout := .piped, stderr := .null }).takeStdin
  let written ← IO.asTask (prio := .dedicated) do
    sink.write bytes
    sink.flush
  let mut data := ByteArray.empty
  let mut failure := none
  try
    for _ in [:bound+1] do
      let chunk ← proc.stdout.read 65536
      if chunk.isEmpty then break
      if data.size + chunk.size > bound then
        failure := some "archive exceeds expanded size limit"
        break
      data := data ++ chunk
  catch e =>
    failure := some e.toString
  if failure.isSome then
    let _ ← proc.kill.toBaseIO
  let code ← proc.wait
  if let some message := failure then return .error message
  if code != 0 then return .error "invalid gzip stream"
  if let .error err := written.get then return .error err.toString
  return .ok data

def read (bytes : ByteArray) (bound : Nat := limit) : IO (Except String (Array Vnpm.Archive.Entry)) := do
  return (← gunzip bytes bound).bind Vnpm.Archive.Tar.read

def manifest (bytes : ByteArray) : IO (Except String Json) := do
  return (← read bytes).bind Vnpm.Archive.Tar.manifest

end Vnpm.Runtime.Archive
