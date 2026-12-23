import Vnpm.Proofs.Bump
import Vnpm.Proofs.ApiConfigText
import Vnpm.Lifecycle.Version
import Vnpm.Lifecycle.Shell

namespace Vnpm.Lifecycle

def VersionStep.isEvent : VersionStep → Bool
  | .event .. => true
  | _ => false

theorem ignored_no_event (pkg : Json) (next : String) :
    ∀ step ∈ versionSteps pkg next true, step.isEvent = false := by
  simp [versionSteps, versionSchedule]
  grind [VersionStep.isEvent]

private theorem events_only (pkg : Json) (name : String) :
    (versionEvent pkg name).filter (!·.isEvent) = [] := by
  simp only [versionEvent]
  split <;> rfl

theorem version_effects (pkg : Json) (next : String) (ignoreScripts : Bool) :
    (versionSteps pkg next ignoreScripts).filter (!·.isEvent) =
      [.save (Package.Bump.manifest pkg next), .git] := by
  cases ignoreScripts
  · simp only [versionSteps, versionSchedule, Bool.false_eq_true, ↓reduceIte, List.filter_append, events_only]
    rfl
  · rfl

private theorem source (pkg : Json) (expected : String) {name : String} {data cmd : Json}
    (h : VersionStep.event name data cmd ∈ versionEvent pkg expected) :
    name = expected ∧ data = pkg ∧ cmd = (pkg.get "scripts").get name ∧ Package.Update.truthy cmd := by
  simp only [versionEvent] at h
  split at h
  · rename_i ok
    simp at h
    obtain ⟨rfl, rfl, rfl⟩ := h
    exact ⟨rfl, rfl, rfl, ok⟩
  · contradiction

theorem event_source {pkg cmd data : Json} {next name : String} {ignoreScripts : Bool}
    (h : VersionStep.event name data cmd ∈ versionSteps pkg next ignoreScripts) :
    ignoreScripts = false ∧ cmd = (pkg.get "scripts").get name ∧ Package.Update.truthy cmd ∧
      (name = "preversion" ∧ data = pkg ∨
       (name = "version" ∨ name = "postversion") ∧ data = Package.Bump.manifest pkg next) := by
  have scripts : (Package.Bump.manifest pkg next).get "scripts" = pkg.get "scripts" := by
    cases pkg with
    | obj fields =>
      simp [Package.Bump.manifest, Json.get, Json.get?, Json.fields, Package.Bump.preserves
        (key := "scripts") _ _ (by decide) (by decide)]
    | _ => rfl
  cases ignoreScripts with
  | true => simp [versionSteps, versionSchedule] at h
  | false =>
    simp [versionSteps, versionSchedule] at h
    rcases h with pre | ver | post
    · obtain ⟨hn, hd, hc, ht⟩ := source _ _ pre
      exact ⟨rfl, hc, ht, .inl ⟨hn, hd⟩⟩
    · obtain ⟨hn, hd, hc, ht⟩ := source _ _ ver
      exact ⟨rfl, by rwa [scripts] at hc, ht, .inr ⟨.inl hn, hd⟩⟩
    · obtain ⟨hn, hd, hc, ht⟩ := source _ _ post
      exact ⟨rfl, by rwa [scripts] at hc, ht, .inr ⟨.inr hn, hd⟩⟩

theorem package_fields {a b : Json} (h : ∀ key ∈ packageKeys, a.get? key = b.get? key) :
    packageEnv a = packageEnv b := by
  unfold packageEnv
  rw [List.flatMap_def, List.flatMap_def]
  congr 1
  apply List.map_congr_left
  intro key mem
  rw [h key mem]

namespace Policy

open Config

theorem parts_mem (name : String) (value : Value) (s : String) :
    s ∈ parts (name, value) ↔ name = "allow-scripts" ∧ Value.text s ∈ value.values := by
  simp only [parts, beq_iff_eq]
  split
  · rename_i h
    simp only [h, true_and, List.mem_filterMap]
    constructor
    · rintro ⟨v, hv, ok⟩
      cases v <;> simp at ok
      subst_vars
      exact hv
    · exact fun h => ⟨.text s, h, rfl⟩
  · simp_all

theorem entriesAt_mem (cfg : Layers) (src : Source) (part : String) :
    part ∈ entriesAt cfg src ↔
      (∃ v, ("allow-scripts", v) ∈ (cfg.atSource src).bindings ∧
        ∃ s, Value.text s ∈ v.values ∧
          ∃ piece ∈ s.splitOn ",", JS.trim piece = part) ∧ part ≠ "" := by
  simp only [entriesAt, Api.ConfigText.script_membership, List.mem_flatMap,
    List.mem_reverse, Prod.exists, parts_mem]
  grind

theorem entriesAt_order (cfg : Layers) (src : Source) (later earlier : Bindings)
    (source : (cfg.atSource src).bindings = later ++ earlier) :
    entriesAt cfg src =
      parseList (earlier.reverse.flatMap parts) ++ parseList (later.reverse.flatMap parts) := by
  simp [entriesAt, source, Api.ConfigText.script_append]

theorem other_source (cfg : Layers) (src other : Source) (layer : Layer)
    (distinct : src ≠ other) :
    entriesAt (cfg.set other layer) src = entriesAt cfg src := by
  simp [entriesAt, Layers.set, distinct]

theorem append_scalar (cfg : Layers) (src : Source) (s : String) (rest : Bindings)
    (source : (cfg.atSource src).bindings = ("allow-scripts", .text s) :: rest) :
    entriesAt cfg src = parseList (rest.reverse.flatMap parts) ++ parseList [s] := by
  rw [entriesAt, source, List.reverse_cons, List.flatMap_append, Api.ConfigText.script_append]
  rfl

end Policy

end Vnpm.Lifecycle
