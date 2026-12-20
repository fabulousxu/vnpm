import Vnpm.Graph.Extension

namespace Vnpm.Graph.Extension

theorem ignore_scripts (root : String) (cfg : Config.Layers) (rest : Config.Bindings)
    (h : (cfg.atSource .cli).bindings = ("ignore-scripts", .flag true) :: rest) :
    plan root (settings cfg) = .ok .disabled := by
  simp [plan, settings, ignored, Config.priority, h, effect]

theorem explicit_scope (root : String) (opts : Settings) (path : String)
    (h : plan root opts = .ok (.explicit path)) :
    opts.ignore = false ∧ path = Config.Path.absolute root opts.file ∧
      (path = root ∨ path.startsWith (root ++ "/") = true) ∧
      (path.endsWith ".mjs" = true ∨ path.endsWith ".cjs" = true) := by
  unfold plan at h
  dsimp only at h
  split at h
  · cases h
  split at h
  · cases h
  split at h
  · split at h
    · cases h
      simp_all
    · cases h
  · cases h

theorem no_ambiguous_default (root : String) (esm cjs : Bool) (path : String)
    (h : choose root esm cjs = .ok (some path)) : esm ≠ cjs := by
  cases esm <;> cases cjs <;> simp [choose] at *

end Vnpm.Graph.Extension
