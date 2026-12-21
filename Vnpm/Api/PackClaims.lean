import Vnpm.Api.PackDigest
import Vnpm.Registry.Manifest

namespace Vnpm.Api.PackClaims

open Integrity

def refused := Api.Archive.failure Integrity.invalid

def parse (raw : String) : Except Api.Error (List Hash) := do
  let tokens := (raw.splitToList SemVer.whitespace).filter (!·.isEmpty)
  if tokens.isEmpty then throw refused
  tokens.mapM fun token => match parseHash token with
    | some h => .ok h
    | none => .error refused

inductive Source where
  | absent
  | unrecognized
  | supplied (expected : List Hash)

/-- A registry string without even an algorithm separator gives the
    caller no usable claim. Never let it override a caller's digest, pass
    a request for signature verification, or authorize persistent output. -/
def source (dist : Json) : Except Api.Error Source := do
  if Package.Update.truthy (dist.get "integrity") then
    let .str raw := dist.get "integrity" | throw refused
    if !raw.contains '-' then return .unrecognized
    return .supplied (← parse raw)
  if Package.Update.truthy (dist.get "shasum") then
    let some hash := Registry.Manifest.integrity dist | throw refused
    return .supplied (← parse hash)
  return .absent

def admitted (value : Source) (strict : Bool) : Except Api.Error (List Hash) :=
  match value with
  | .unrecognized => if strict then .error refused else .ok []
  | .absent => .ok []
  | .supplied hashes => .ok hashes

def overlap (xs ys : List Hash) (alg : Algorithm) :=
  xs.any fun x => x.alg == alg && ys.any (fun y => y.alg == alg && y.digest == x.digest)

def shared (xs ys : List Hash) :=
  xs.filter fun x => ys.any (·.alg == x.alg)

def conflict (xs ys : List Hash) (first : Algorithm) : Api.Error :=
  {code := "EINTEGRITY", message :=
    s!"Integrity checksum failed when using {first.label}: wanted {Integrity.render xs} but got {Integrity.render ys}."}

/-- The public SRI string preserves the caller's alternatives. Keep
    both original sets separately for checking the actual bytes. -/
structure Plan where
  caller : List Hash
  registry : List Hash

def merge (xs ys : List Hash) : Except Api.Error Plan := do
  let common := shared xs ys
  if let some first := common.head? then
    let some top := strongest common | throw refused
    if !overlap xs ys top then throw (conflict xs ys first.alg)
    unless common.all (fun x => overlap xs ys x.alg) do
      throw {message := "hashes do not match, cannot update integrity"}
  return ⟨xs,ys⟩

def Plan.sri (p : Plan) : Json :=
  if p.caller.isEmpty && p.registry.isEmpty then .null
  else .str (PackDigest.display p.caller p.registry)

def Plan.measurements (p : Plan) :=
  ([Algorithm.sha512] ++ (strongest p.caller).toList ++ (strongest p.registry).toList).eraseDups

def plan : Json → Except Api.Error Plan
  | .arr [claim,.obj dist,.bool strict] => do
    let xs ← match claim with
      | .null => pure []
      | .str raw => parse raw
      | _ => throw invalid
    let incoming ← source (.obj dist)
    let ys ← admitted incoming strict
    merge xs ys
  | _ => .error invalid

def check (hashes : List Hash) (body : ByteArray) (measured : List Hash) : Except Api.Error Unit := do
  if hashes.isEmpty then return
  let some alg := strongest hashes | throw refused
  let some h := measured.find? (·.alg == alg) | throw invalid
  let _ ← (accept hashes body h).mapError Api.Archive.failure

def release (p : Plan) (body : ByteArray) (measured : List Hash) : Wire.Reply := do
  check p.caller body measured
  check p.registry body measured
  let some pin := measured.find? (·.alg == .sha512) | throw invalid
  return ⟨.str pin.render,body⟩

end Vnpm.Api.PackClaims
