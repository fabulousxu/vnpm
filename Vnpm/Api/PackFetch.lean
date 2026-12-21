import Vnpm.Api.PackStore
import Vnpm.Api.PackSteps
import Vnpm.Api.PackDigest

namespace Vnpm.Api.PackFetch

open Package Integrity

/-- A resolved archive must stay the requested kind. A registry document
    cannot switch its tarball to a local path, even if files are enabled. -/
def sameSource (s : Spec.Result) (location : String) (registry : Bool) : Bool :=
  (s.type == "remote" || (!registry && s.type == "file" && Pack.absolute location)) &&
    s.fetch? == some location

def follow (s : Spec.Result) (location : String) (policy : Json) (registry : Bool) : Result := do
  if !sameSource s location registry then
    throw {code := "EPACKUNSAFE",message := "Unsupported or changed archive location"}
  Pack.authorize s policy false registry
  return Pack.describe s true false

def resolved : Json → Result
  | .arr [.str path,.obj policy,.bool registry] => do
    if path.contains '\x00' then throw invalid
    let s ← (Spec.parse ⟨"/","/"⟩ path).mapError fun e => {code := e.code,message := e.message}
    follow s path (.obj policy) registry
  | _ => .error invalid

def useCache (preferOnline : Bool) (claim : Option String) :=
  !preferOnline && claim.isSome

def lookup : Json → Result
  | .arr [.bool online,raw] => do
    let claim ← match raw with
      | .null => pure none
      | .str sri =>
        let hashes := Integrity.parse sri
        if hashes.isEmpty then throw (Api.Archive.failure Integrity.invalid)
        else pure (some (Integrity.render hashes))
      | _ => throw invalid
    return .arr [.bool (useCache online claim),(claim.map Json.str).getD .null]
  | _ => .error invalid

def miss : Json → Result
  | .str code => .ok (.arr [.bool (PackSteps.retriable code),
      .bool (code == "EINTEGRITY" || code == "Z_DATA_ERROR")])
  | _ => .error invalid

/-- cacache stores under the first measurement. The index describes
    measurements, not caller-supplied hints, alternative hashes or options.
    The write still needs evidence for the strongest returned claim. -/
structure Record where
  payload : Verified
  primary : Hash
  rest : List Hash

def Record.index (r : Record) := Integrity.render (r.primary :: r.rest)

def record (claim : String) (bytes : ByteArray) (actual : List Hash) : Except Api.Error Record := do
  let first :: rest := actual | throw invalid
  let expected := Integrity.parse claim
  let some alg := strongest expected | throw (Api.Archive.failure Integrity.invalid)
  let some measured := actual.find? (·.alg == alg) | throw (Api.Archive.failure Integrity.invalid)
  match accept expected bytes measured with
  | .error e => throw (Api.Archive.failure e)
  | .ok verified => return ⟨verified,first,rest⟩

end Vnpm.Api.PackFetch
