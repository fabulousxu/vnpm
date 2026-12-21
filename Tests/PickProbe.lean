import Lean.Data.Json
import Vnpm.Registry.Manifest
import Vnpm.Registry.Pick

namespace Tests.PickProbe

open Vnpm Registry Package

def platform (raw : String) : Lean.Json := Id.run do
  let .ok d := Json.parse raw | return .null
  let pkg := d.get "pkg"
  let force := d.get "force" == .bool true
  let env : Platform.Environment := ⟨d.text "os", d.text "cpu", d.text "libc"⟩
  return Lean.toJson [Platform.engineOk pkg (d.text "npm") (d.text "node") force,
    Platform.platformOk pkg env force]

def registryManifest (raw : String) : Lean.Json := Id.run do
  let .ok d := Json.parse raw | return .null
  let .ok spec := Spec.parse ⟨"/", "/"⟩ (d.text "spec") | return .null
  let some (target, _) := spec.registryTarget? | return .null
  match Manifest.select target (d.get "doc") {} with
  | .ok m => return .arr #[.str "ok", .str m.render]
  | .error e => return .arr #[.str e.code, .str e.message]

def order (raw : String) : Lean.Json := Id.run do
  let .ok (.arr keys) := Json.parse raw | return .null
  let mut items : Array Pick.Candidate := #[]
  for k in keys, idx in [:keys.length] do
    let .str key := k | return .null
    let some ver := SemVer.parse key true | return .null
    items := items.push ⟨toString idx, ver, .null, 0⟩
  return Lean.toJson ((RunSort.order Pick.ahead items.toList).map (·.key))

def check (raw : String) : Lean.Json := Id.run do
  let .ok d := Json.parse raw | return .null
  let o := d.get "opts"
  let opts : Pick.Options := {
    defaultTag := (o.get "defaultTag").string?.getD "latest"
    node := o.text "nodeVersion", npm := o.text "npmVersion", before := ReleaseTime.millis (o.text "before")
    includeStaged := o.get "includeStaged" == .bool true, avoid := o.text "avoid"
    avoidStrict := o.get "avoidStrict" == .bool true }
  match Pick.pick (d.get "doc") (d.text "wanted") opts with
  | .ok m => return .arr #[.str "ok", .str m.render]
  | .error e => return .arr #[.str e.code, .str e.message, Lean.toJson e.kind]

end Tests.PickProbe
