import Vnpm.Api.PackRegistry

namespace Vnpm.Api.PackTrust

open Audit.Signatures

structure Input where
  metadata : Metadata
  ring : List Key

def failure (e : Audit.Signatures.Error) : Api.Error := {code := e.code,message := e.message}

def rejection (m : Metadata) (bad : Failure) : Api.Error :=
  {code := bad.problem.code, message := bad.message,
    details := [("keyid",.str (bad.keyId.getD "")),("signature",.str (bad.signature.getD "")),
      ("resolved",.str (m.resolved.getD "")),("integrity",.str (m.integrity.getD ""))]}

def published (time : Json) : String :=
  if Package.Update.truthy time then time.string?.getD "" else missingTime

def manifest (name version uri : String) (time : Json) (claims : PackClaims.Plan)
    (entries : List Signature) : Except Api.Error Metadata := do
  let info : Info := ⟨name,version,"","",""⟩
  if !canonical info || (Registry.Address.parse uri).isNone then throw invalid
  let input : Metadata := {
    info, resolved := some uri, integrity := claims.sri.string?,
    published := published time, signatures := entries, attestations := none}
  (guardIntegrity input).mapError failure

def read : Json → Except Api.Error Input
  | .arr [.str name,.str version,.str url,time,input,.arr values,.arr publicKeys] => do
    let .arr [_,_,.bool true] := input | throw invalid
    let claims ← PackClaims.plan input
    let entries ← (values.mapM signature).mapError failure
    let m ← manifest name version url time claims entries
    let ring ← (publicKeys.mapM (key false)).mapError failure
    return ⟨m,ring⟩
  | _ => .error invalid

/-- Absence of signatures is not a positive authentication result. -/
def reply (m : Metadata) : Except Audit.Signatures.Error (Except Failure Bool) → Result
  | .error e => .error (failure e)
  | .ok (.error bad) => .error (rejection m bad)
  | .ok (.ok signed) => .ok (.bool signed)

end Vnpm.Api.PackTrust
