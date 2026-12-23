import Vnpm.Package.Normalize
import Vnpm.Data.Collate
import Vnpm.Package.Spec
import Vnpm.SemVer.Relations

namespace Vnpm.Package.Dependencies

inductive SaveType where
  | prod | dev | optional | peer | peerOptional
  deriving Repr, DecidableEq

def SaveType.field : SaveType → String
  | .prod => "dependencies"
  | .dev => "devDependencies"
  | .optional => "optionalDependencies"
  | .peer | .peerOptional => "peerDependencies"

def SaveType.parse? : String → Option SaveType
  | "prod" => some .prod
  | "dev" => some .dev
  | "optional" => some .optional
  | "peer" => some .peer
  | "peerOptional" => some .peerOptional
  | _ => none

def SaveType.isPeer (k : SaveType) := k == .peer || k == .peerOptional

def present (pkg : Json) (k : SaveType) (name : String) :=
  ((pkg.get k.field).get? name).isSome

def infer (pkg : Json) (name : String) : SaveType :=
  if present pkg .dev name then .dev
  else if present pkg .optional name then .optional
  else if present pkg .prod name then .prod
  else if present pkg .peer name then
    if Update.truthy (((pkg.get "peerDependenciesMeta").get name).get "optional") then .peerOptional
    else .peer
  else .prod

def dropEntry (pkg : Json) (field name : String) : Json :=
  let current := pkg.get field
  if (current.get? name).isNone then pkg
  else
    let next := current.erase name
    if next.fields.isEmpty then pkg.erase field else pkg.set field next

def delete (pkg : Json) (k : SaveType) (name : String) : Json :=
  let next := dropEntry pkg k.field name
  if k.isPeer && present pkg k name then dropEntry next "peerDependenciesMeta" name else next

def set (pkg : Json) (k : SaveType) (name : String) (spec : Json) : Json :=
  pkg.set k.field ((pkg.get k.field).set name spec)

def remove (pkg : Json) (names : List String) : Json := Id.run do
  if names.isEmpty then return pkg
  let mut next := pkg
  for kind in [SaveType.dev, .optional, .prod, .peer] do
    for name in names do next := delete next kind name
  let .arr bundled := next.get "bundleDependencies" | return next
  let kept := bundled.filter fun n => !names.any (fun name => n == .str name)
  if kept.isEmpty then return next.erase "bundleDependencies"
  return next.set "bundleDependencies" (.arr kept)

structure Change where
  pkg : Json
  warnings : List String := []
  deriving Repr

def incompatible : SaveType → List SaveType
  | .prod => [.dev, .peer]
  | .dev => [.prod]
  | .optional => [.peer]
  | .peer | .peerOptional => [.prod, .optional]

def specFor (pkg : Json) (k : SaveType) (name raw : String) : Json :=
  if raw == "*" then (pkg.get k.field).get name (.str raw) else .str raw

def markPeer (pkg : Json) (k : SaveType) (name : String) (value : Json) : Json := Id.run do
  let mut next := pkg
  let metadata := pkg.get "peerDependenciesMeta"
  let attrs := metadata.get name
  if k == .peerOptional || Update.truthy (attrs.get "optional") then
    let updated := attrs.set "optional" (.bool (k == .peerOptional))
    next := next.set "peerDependenciesMeta" (metadata.set name updated)
  if present next .dev name then next := set next .dev name value
  return next

def bundle (pkg : Json) (name : String) : Json :=
  let names := ((pkg.get "bundleDependencies").items.filterMap Json.string? ++ [name]).eraseDups
  pkg.set "bundleDependencies" (.arr ((Collate.sortBy names id).map Json.str))

def replacement (old next name : String) :=
  "Removing " ++ old ++ "." ++ name ++ " in favor of " ++ next ++ "." ++ name

def addOne (state : Change) (kind : Option SaveType) (saveBundle : Bool)
    (name raw : String) : Change := Id.run do
  let k := kind.getD (infer state.pkg name)
  let mut out := state
  for old in incompatible k do
    if present out.pkg old name then
      let warning := replacement old.field k.field name
      out := ⟨delete out.pkg old name, out.warnings ++ [warning]⟩
  let value := specFor out.pkg k name raw
  let mut pkg := set out.pkg k name value
  if k == .optional then pkg := set pkg .prod name value
  if k.isPeer then pkg := markPeer pkg k name value
  if saveBundle && !k.isPeer then pkg := bundle pkg name
  return {out with pkg}

def add (pkg : Json) (specs : List (String × String)) (kind : Option SaveType := none)
    (saveBundle := false) : Change :=
  specs.foldl (fun out (name, spec) => addOne out kind saveBundle name spec) {pkg}

def preferred (savePrefix version : String) :=
  if version.isEmpty then "*" else savePrefix ++ version

/-- Retain the requested range if the default range would admit versions
    outside of it. Exact version requests use the configured save prefix. -/
def savedRange (savePrefix version raw : String) (isRange : Bool) : String := Id.run do
  let proposed := preferred savePrefix version
  if !isRange || raw == "*" then return proposed
  let some requested := SemVer.Range.parse raw true | return raw
  let some candidate := SemVer.Range.parse proposed true | return raw
  return if candidate.subset requested then proposed else raw

end Vnpm.Package.Dependencies
