import Vnpm.Integrity.Check

namespace Vnpm.Runtime

open Integrity

/-- Fixed executable and enum-derived arguments. Inputs are binary stdin,
    independent of project paths, shell parsing and user OpenSSL settings. -/
def digest (alg : Algorithm) (bytes : ByteArray) : IO ByteArray := do
  let output ← IO.Process.binOutput {
    cmd := "/usr/bin/openssl", inheritEnv := false
    args := #["dgst", "-" ++ alg.label, "-binary"]} (some bytes)
  if output.exitCode != 0 || output.stdout.size != alg.bytes then
    throw (IO.userError ("digest backend failed for " ++ alg.label))
  return output.stdout

def measure (alg : Algorithm) (data : ByteArray) : IO Hash := do
  return {alg, digest := Binary.base64 (← digest alg data)}

def verify (sri : String) (data : ByteArray) (size : Option Nat := none) :
    IO (Except Integrity.Error Verified) := do
  let expected := Integrity.parse sri
  let some alg := strongest expected | return .error invalid
  return accept expected data (← measure alg data) size

end Vnpm.Runtime
