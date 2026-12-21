import Vnpm.Integrity.Check

namespace Vnpm.Runtime

open Integrity

namespace Digest

@[extern "vnpm_evp_digest"]
private opaque evp (name : @& String) (bytes : @& ByteArray) : IO ByteArray

def checked (alg : Algorithm) (bytes : ByteArray) : Except String ByteArray :=
  if bytes.size == alg.bytes then .ok bytes else .error ("digest backend failed for " ++ alg.label)

def overrides := ["OPENSSL_CONF", "OPENSSL_CONF_INCLUDE", "OPENSSL_MODULES", "OPENSSL_ENGINES",
  "OPENSSL_INIT_DEBUG", "OPENSSL_TRACE", "OPENSSL_ia32cap", "OPENSSL_armcap"]

/-- Fixed executable and enum-derived arguments. Inputs are binary stdin,
    independent of project paths, shell parsing and user OpenSSL settings. -/
def isolated (alg : Algorithm) (bytes : ByteArray) : IO ByteArray := do
  let output ← IO.Process.binOutput {
    cmd := "/usr/bin/openssl", inheritEnv := false
    args := #["dgst", "-" ++ alg.label, "-binary"]} (some bytes)
  if output.exitCode != 0 then
    throw (IO.userError ("digest backend failed for " ++ alg.label))
  return output.stdout

def compute (alg : Algorithm) (bytes : ByteArray) : IO ByteArray := do
  for key in overrides do
    if (← IO.getEnv key).isSome then return ← isolated alg bytes
  evp alg.label bytes

end Digest

/-- Accept only a successful result of exactly the selected digest's width.
    An OpenSSL failure is final. Do not retry with another algorithm. -/
def digest (alg : Algorithm) (bytes : ByteArray) : IO ByteArray := do
  match Digest.checked alg (← Digest.compute alg bytes) with
  | .ok out => return out
  | .error e => throw (IO.userError e)

def measure (alg : Algorithm) (data : ByteArray) : IO Hash := do
  return {alg, digest := Binary.base64 (← digest alg data)}

def verify (sri : String) (data : ByteArray) (size : Option Nat := none) :
    IO (Except Integrity.Error Verified) := do
  let expected := Integrity.parse sri
  let some alg := strongest expected | return .error invalid
  return accept expected data (← measure alg data) size

end Vnpm.Runtime
