import Vnpm.Api.PackPick
import Vnpm.Api.PackClaims
import Vnpm.Audit.RegistrySignature

namespace Vnpm.Api.PackRegistry

open Package Registry

def mismatch (message : String) (expected found : Json) : Error :=
  {code := "EMANIFESTMISMATCH",message,details := [("expected",expected),("found",found)]}

def ident (name : String) (raw : Json) : Audit.Signatures.Info :=
  ⟨name,raw.text "version","","",""⟩

/-- Check the original identity before normalization can rewrite _id.
    The version slots supplied by JS refer to the very same dist object,
    including in a staged entry and in a shallow copy of a picked entry. -/
def validate (name : String) (raw : Json) (keys : List String) : Except Error Unit :=
  let id := raw.text "name" "undefined" ++ "@" ++ raw.text "version" "undefined"
  match Audit.Signatures.identity (ident name raw) raw with
  | .error e =>
    if raw.text "name" != name then .error (mismatch e.message (.str name) (.str id))
    else .error (mismatch e.message (.str id) (raw.get "_id"))
  | .ok _ =>
    if keys.isEmpty || !keys.all (· == raw.text "version") then
      .error (mismatch (s!"{id} registry manifest has mismatched version: " ++
        "listed in the packument as " ++ String.intercalate ", " keys)
        (.arr (keys.map Json.str)) (.str id))
    else .ok ()

/-- Only a URL from dist.tarball may initiate a registry download. Do
    not act on an arbitrary _resolved left in untrusted metadata. -/
def address (raw : Json) : Except Error String := do
  let some address := ((raw.get "dist").get "tarball").string? |
    throw {code := "EPACKUNSAFE",message := "Invalid package manifest: no `dist.tarball` field"}
  let some _ := Address.parse address | throw Transport.badUrl
  return address

def fields := ["_id","bundleDependencies","bundledDependencies","overrides",
  "dependencies","scripts","funding","_time","_resolved","_from"]

/-- Deletions from a nested object also affect callers holding a reference
    to it, even when the parent property is removed afterwards. -/
def deletions (raw normalized : Json) (key : String) : List Json :=
  if key != "dependencies" && key != "scripts" then [] else
  let old := raw.get key
  let kept := Update.entries (normalized.get key)
  if old.fields.isEmpty && old.items.isEmpty then [] else
    (Update.entries old).filterMap fun (k,v) =>
      if (kept.lookup k).isNone || (key == "scripts" && v.string?.isNone) then
        some (.arr [.str "drop",.str key,.str k])
      else none

def effect (raw normalized : Json) (key : String) : List Json :=
  let nested := deletions raw normalized key
  if raw.get? key == normalized.get? key then nested
  else nested ++ [match normalized.get? key with
    | none => .arr [.str "erase",.str key]
    | some value =>
      if key == "dependencies" || (key == "scripts" && (raw.get? key).isSome) then
        .arr [.str "keep",.str key]
      else if key == "bundleDependencies" && (raw.get? key).isNone &&
          value == raw.get "bundledDependencies" then
        .arr [.str "copy",.str key,.str "bundledDependencies"]
      else .arr [.str "set",.str key,value]]

def edits (target : Spec.Request) (times raw : Json) :=
  let normalized := Manifest.describe target times raw
  fields.flatMap (effect raw normalized)

def inspect (target : Spec.Request) (times raw : Json) (keys : List String) : Result := do
  let some name := target.name | throw invalid
  validate name raw keys
  let resolved ← address raw
  return .arr [.str resolved,.arr (edits target times raw)]

def plan : Json → Result
  | .arr [.str name,.str wanted,times,.obj raw,.arr versions] => do
    let target ← Packument.target name wanted
    let keys ← versions.mapM fun item =>
      match item with
      | .str key => Except.ok key
      | _ => Except.error invalid
    inspect target times (.obj raw) keys
  | _ => .error invalid

end Vnpm.Api.PackRegistry
