import Vnpm.Package.Init.Metadata
import Vnpm.Proofs.Object

namespace Vnpm.Package.Init

open Config

theorem privacy_preserves {pkg : Json} {v : Json} (found : pkg.get? "private" = some v)
    (cfg : Layers) : (privacy cfg pkg).get? "private" = some v := by
  unfold privacy
  split <;> simp [Json.get_setIfMissing, found, Option.or]

theorem privacy_missing {pkg : Json} (absent : pkg.get? "private" = none)
    (cfg : Layers) : (privacy cfg pkg).get? "private" =
      match cfg.find "init-private" with
      | none | some (.defaults, _) => none
      | some (_, value) => some (Json.bool (value == .flag true)) := by
  unfold privacy
  split <;> simp_all [Json.get_setIfMissing, Option.or] <;> grind

theorem entry_index {fs : Facts} (present : "index.js" ∈ fs.entries) :
    entryPoint fs = "index.js" := by
  simp [entryPoint, List.find?, present, Option.or]

theorem gyp_existing (files : List String) (data : Json)
    (already : Update.truthy ((data.get "scripts").get "install") ∨
      Update.truthy ((data.get "scripts").get "preinstall")) :
    gyp files data = data := by
  rcases already with h | h <;> simp [gyp, h]

theorem gyp_disabled (files : List String) (data : Json) (disabled : data.get "gypfile" = .bool false) :
    gyp files data = data := by
  simp [gyp, disabled]

end Vnpm.Package.Init
