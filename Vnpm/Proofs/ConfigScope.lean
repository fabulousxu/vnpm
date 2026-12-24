import Vnpm.Config.Defaults
import Vnpm.Proofs.Config
import Vnpm.Proofs.Json

namespace Vnpm.Config

theorem canonicalScope_result (v : Value) (name : String) (h : canonicalScope? v = some name) :
    name = "@" ++ v.render ∧ ¬v.render.startsWith "@" := by
  simp [canonicalScope?,guard,Option.bind_eq_some_iff] at h
  simp [String.startsWith_string_iff]
  grind

theorem canonicalScope_fixed (v : Value) (name : String) (h : canonicalScope? v = some name) :
    canonicalScope? (.text name) = none := by
  have starts : name.startsWith "@" := by
    rw [(canonicalScope_result v name h).1, String.startsWith_string_iff, String.toList_append]
    exact List.prefix_append ..
  simp [canonicalScope?, Value.render, starts, guard]

theorem Layer.withScope_lookup (layer : Layer) (src : Source) (before : Value) (name : String)
    (old : layer.bindings.lookup "scope" = some before) :
    (layer.withScope src name).bindings.lookup "scope" = some (.text name) := by
  suffices h : (layer.replace "scope" (.text name)).bindings.lookup "scope" = some (.text name) by
    unfold withScope
    split <;> exact h
  unfold replace
  generalize layer.bindings = bs at *
  induction bs with
  | nil => contradiction
  | cons entry rest ih =>
    obtain ⟨key,value⟩ := entry
    by_cases e : "scope" = key
    · subst key; simp
    · simp only [List.lookup_cons,beq_eq_false_iff_ne.mpr e] at old
      simpa [List.lookup_cons,beq_eq_false_iff_ne.mpr e] using ih old

theorem Layer.withScope_snapshot (layer : Layer) (src : Source) (name : String) :
    (layer.withScope src name).raw = layer.raw ∧ (layer.withScope src name).path = layer.path := by
  unfold withScope
  split <;> exact ⟨rfl,rfl⟩

theorem Layer.pending_source (layer : Layer) (src : Source) (name : String) :
    (layer.withScope src name).pendingScope =
      if scopeFile src then some name else layer.pendingScope := by
  unfold withScope
  split <;> rfl

theorem Layer.document_field (layer : Layer) (key : String) (ne : key ≠ "scope") :
    layer.document.entries.lookup key = (Ini.decode (layer.raw.getD "")).entries.lookup key := by
  simp only [document]
  split
  · rfl
  · exact Json.lookup_put_other ne ..

theorem scope_owner (cfg : Layers) (src : Source) (v : Value) (name : String)
    (selected : cfg.find "scope" = some (src,v)) (changed : canonicalScope? v = some name) :
    (normalizeScope cfg).find "scope" = some (src,.text name) := by
  obtain ⟨origin,high,low,eq,missing⟩ := (Layers.find_iff ..).mp selected
  apply (Layers.find_iff ..).mpr
  simp only [normalizeScope, selected, changed]
  constructor
  · simp only [Layers.read,Layers.set,↓reduceIte]
    exact Layer.withScope_lookup _ _ _ _ origin
  · refine ⟨high,low,eq,?_⟩
    intro other mem
    have ne : other ≠ src := by
      intro e
      subst other
      rw [missing src mem] at origin
      contradiction
    simpa [Layers.read, Layers.set, ne] using missing other mem

theorem scope_other (cfg : Layers) (src other : Source) (v : Value)
    (selected : cfg.find "scope" = some (src,v)) (ne : other ≠ src) :
    (normalizeScope cfg).atSource other = cfg.atSource other := by
  simp only [normalizeScope, selected]
  split <;> simp [Layers.set,ne]

theorem scope_snapshot (cfg : Layers) (src : Source) :
    ((normalizeScope cfg).atSource src).raw = (cfg.atSource src).raw ∧
    ((normalizeScope cfg).atSource src).path = (cfg.atSource src).path := by
  unfold normalizeScope
  split
  · rename_i owner v _
    split
    · by_cases h : src = owner
      · subst src
        simp only [Layers.set,↓reduceIte]
        exact Layer.withScope_snapshot ..
      · simp [Layers.set,h]
    · exact ⟨rfl,rfl⟩
  · exact ⟨rfl,rfl⟩

theorem scope_document (cfg : Layers) (src : Source) (v : Value) (name : String)
    (selected : cfg.find "scope" = some (src,v)) (changed : canonicalScope? v = some name)
    (file : scopeFile src) :
    ((normalizeScope cfg).atSource src).document.entries.lookup "scope" = some (.str name) := by
  simp [normalizeScope, selected, changed, Layers.set, Layer.document, Layer.pending_source,
    file, Json.lookup_put]

theorem scope_idempotent (cfg : Layers) : normalizeScope (normalizeScope cfg) = normalizeScope cfg := by
  cases selected : cfg.find "scope" with
  | none => simp [normalizeScope,selected]
  | some atKey =>
    obtain ⟨src,v⟩ := atKey
    cases updated : canonicalScope? v with
    | none => simp [normalizeScope,selected,updated]
    | some name =>
      have chosen := scope_owner _ _ _ _ selected updated
      generalize normalizeScope cfg = output at *
      simp [normalizeScope,chosen,canonicalScope_fixed v name updated]

end Vnpm.Config
