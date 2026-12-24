import Vnpm.CLI.Diagnostics
import Vnpm.CLI.Trace

namespace Vnpm.Config.Switches

open Vnpm.CLI Vnpm.Workspaces

/-- The same array causes the early warning without granting Boolean true. -/
theorem force_sequence (cfg : Layers) (items : List (Option Json))
    (raw : cfg.get "force" = some (.sequence items)) :
    cfg.enabled "force" = true ∧ cfg.flag "force" = false := by
  simp [Layers.flag, Layers.enabled, raw, Value.truthy]

theorem force_section (cfg : Layers) (isSection : Bool) (fields : Json.Fields)
    (raw : cfg.get "force" = some (.record isSection fields)) :
    cfg.enabled "force" = true ∧ cfg.flag "force" = false := by
  simp [Layers.flag, Layers.enabled, raw, Value.truthy]

theorem timing_text (cfg : Layers) (s : String) (raw : cfg.get "timing" = some (.text s)) :
    Trace.visible (cfg.string "loglevel") (cfg.flag "timing") .timing =
      (cfg.string "loglevel" != "silent" && !s.isEmpty) := by
  simp [Trace.visible, Layers.flag, Layers.enabled, raw, Value.truthy]

theorem global_array (cfg : Layers) (items : List (Option Json))
    (raw : cfg.get "global" = some (.sequence items)) :
    cfg.isGlobal = true := by
  simp [Layers.isGlobal, Layers.enabled, raw, Value.truthy]

theorem usage_section (cfg : Layers) (isSection : Bool) (fields : Json.Fields)
    (raw : cfg.get "usage" = some (.record isSection fields)) :
    cfg.flag "usage" = true := by
  simp [Layers.flag, Layers.enabled, raw, Value.truthy]

theorem filters_array (cfg : Layers) (items : List (Option Json))
    (raw : cfg.get "workspace" = some (.sequence items)) :
    hasFilters cfg = true ↔ items ≠ [] := by
  cases items <;> simp [hasFilters, raw]

theorem section_without_length (cfg : Layers) (isSection : Bool) (fields : Json.Fields)
    (raw : cfg.get "workspace" = some (.record isSection fields))
    (absent : fields.lookup "length" = none) :
    workspaceConflict? cfg = none ∧ requested cfg = cfg.flag "workspaces" := by
  simp [workspaceConflict?, filterError?, guard, requested, hasFilters, raw, absent]
  split <;> rfl

theorem nonempty_filters (cfg : Layers) (x : Option Json) (xs : List (Option Json))
    (raw : cfg.get "workspace" = some (.sequence (x :: xs))) :
    requested cfg = true := by
  simp [requested, hasFilters, raw]

theorem false_with_null (cfg : Layers) (off : cfg.get "workspaces" = some (.flag false))
    (raw : cfg.get "workspace" = some .null) :
    workspaceConflict? cfg =
      some (commandError cfg "" "Cannot read properties of null (reading 'length')") := by
  simp [workspaceConflict?, filterError?, guard, off, raw, Value.render]
  rfl

theorem null_on_execute (cfg : Layers) (off : cfg.flag "workspaces" = false)
    (raw : cfg.get "workspace" = some .null) (supports ignoreImplicit : Bool) :
    workspaceError? cfg supports ignoreImplicit =
      some (commandError cfg "" "Cannot read properties of null (reading 'length')") := by
  simp [workspaceError?, filterError?, guard, off, raw, Value.render]
  rfl

theorem all_short_circuits (cfg : Layers) (onMode : cfg.flag "workspaces" = true)
    (localMode : cfg.isGlobal = false) :
    workspaceError? cfg true false = none := by
  simp [workspaceError?, onMode, localMode]

end Vnpm.Config.Switches
