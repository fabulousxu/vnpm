import Vnpm.Proofs.DependencyRules
import Vnpm.CLI.Trace

namespace Vnpm.Config.Dependencies

theorem cache_path (cfg : Layers) (keys : List String) (path : String)
    (read : cfg.get "cache" = some (.text path)) :
    fieldFailure cfg keys "cache" = none := by
  simp [fieldFailure,read,guard]

theorem cache_invalid (cfg : Layers) (keys : List String) (value : Value)
    (read : cfg.get "cache" = some value) (invalid : ∀ s, value ≠ .text s) :
    fieldFailure cfg keys "cache" = some (.pathType "path" value) := by
  cases value <;> simp [fieldFailure,read,guard] <;> first | rfl | exact False.elim (invalid _ rfl)

theorem cafile_disabled (cfg : Layers) (keys : List String) (v : Value)
    (read : cfg.get "cafile" = some v) (off : v.truthy = false) :
    fieldFailure cfg keys "cafile" = none := by
  simp [fieldFailure,read,off,guard]

theorem age_with_date (cfg : Layers) (keys : List String) (own : "before" ∈ keys) :
    fieldFailure cfg keys "min-release-age" = none := by
  cases h : cfg.get "min-release-age" <;> simp [fieldFailure,h,own,guard]

theorem age_section (cfg : Layers) (keys : List String) (xs : Json.Fields)
    (absent : "before" ∉ keys) (raw : cfg.get "min-release-age" = some (.record true xs)) :
    fieldFailure cfg keys "min-release-age" = some (.plain Validation.conversionError) := by
  simp [fieldFailure,raw,absent,guard,Value.noPrimitive]

theorem exclude_array (cfg : Layers) (keys : List String) (v : Value)
    (raw : cfg.get "min-release-age-exclude" = some v) (array : v.slots?.isSome) :
    fieldFailure cfg keys "min-release-age-exclude" =
      if v.noPrimitive then some (.plain Validation.conversionError) else none := by
  cases h : v.noPrimitive <;> simp [fieldFailure,raw,array,h,guard]

theorem exclude_section (cfg : Layers) (keys : List String) (xs : List ArrayItem) (obj : Json.Fields)
    (raw : cfg.get "min-release-age-exclude" = some (.indexed xs)) (member : .section obj ∈ xs) :
    fieldFailure cfg keys "min-release-age-exclude" = some (.plain Validation.conversionError) := by
  have bad : (Value.indexed xs).noPrimitive := List.any_eq_true.mpr ⟨_,member,by simp [ArrayItem.hasSection]⟩
  simp [exclude_array cfg keys _ raw rfl,bad]

theorem exclude_holes (cfg : Layers) (keys : List String) (n : Nat)
    (raw : cfg.get "min-release-age-exclude" = some (.indexed (List.replicate n .hole))) :
    fieldFailure cfg keys "min-release-age-exclude" = none := by
  rw [exclude_array cfg keys _ raw rfl]
  have clear : (Value.indexed (List.replicate n .hole)).noPrimitive = false := by
    simp [Value.noPrimitive,badStringSlot,ArrayItem.slot,ArrayItem.hasSection]
  simp [clear]

theorem search_string (cfg : Layers) (keys : List String) (s : String)
    (raw : cfg.get "searchexclude" = some (.text s)) :
    fieldFailure cfg keys "searchexclude" = none := by
  simp [fieldFailure,raw,guard]

theorem code_preserved (cfg : Layers) (src : Source) (layer : Layer) (why : String)
    (h : cfg.flattenFailure = some why) :
    (applySource cfg src layer).flattenCode = cfg.flattenCode := by
  simp [applySource,h,Layers.set]

theorem first_code (cfg cur : Layers) (rest : List Source) (why : String)
    (h : cur.flattenFailure = some why) :
    (rest.foldl (fun acc src => applySource acc src (cfg.atSource src)) cur).flattenCode =
      cur.flattenCode := by
  induction rest generalizing cur with
  | nil => rfl
  | cons src rest ih =>
    exact (ih _ (error_preserved _ _ _ _ h)).trans (code_preserved _ _ _ _ h)

end Vnpm.Config.Dependencies

namespace Vnpm.CLI

open Config

theorem export_failure_at (cfg : Layers) :
    exportFailure cfg = true ↔ ∃ key ∈ ["editor","node-options","node-gyp"],
      ∃ v, cfg.get key = some v ∧ v.noPrimitive = true := by
  simp only [exportFailure, List.any_eq_true, Option.any_eq_true]

theorem export_failure_first (loaded : Runtime.Loaded) (failed : exportFailure loaded.exportConfig = true) :
    setupFailure loaded = some ((dynamicFailure loaded.exportConfig).getD
        (.plain Validation.conversionError)) := by
  cases h : dynamicFailure loaded.exportConfig <;> simp [setupFailure,exportIssue,h,failed]

theorem flatten_before_display (loaded : Runtime.Loaded) (msg : String)
    (failed : loaded.config.flattenFailure = some msg) :
    setupFailure loaded = some ((exportIssue loaded.exportConfig).getD
      ⟨msg,loaded.config.flattenCode⟩) := by
  cases h : exportIssue loaded.exportConfig <;> simp [setupFailure,h,failed]

theorem setup_no_cache (loaded : Runtime.Loaded) (args : Argv) (issue : SetupIssue)
    (failed : setupFailure loaded = some issue) :
    Trace.cachePath? loaded args = none := by
  simp [Trace.cachePath?,failed]

end Vnpm.CLI
