import Vnpm.Api.ExecPolicy

namespace Vnpm.Api.ExecPolicy

open Lifecycle ScriptIdentity

theorem enabled_iff (strict ignored danger : Bool) :
    required strict ignored danger = true ↔ strict ∧ ignored = false ∧ danger = false := by
  simp [required, Review.enabled, and_comm]

theorem explicit_source (registry version : Bool) (src : String) :
    shape (some registry) src version = registry := by
  simp [shape]

theorem absent_registry (version : Bool) :
    shape none "" version = version ∧ shape none "" true = true := by
  simp [shape]

theorem fallback_hidden (s : Subject) (h : store s) (known : Option Bool) :
    (sources s false known).links = [] := by
  simp [sources,h]

theorem store_no_evidence (s : Subject) (h : store s) (absent : s.registry = false)
    (empty : Bool) : registryNode (sources s empty none) = false := by
  simp [registryNode,sources,h,absent]

theorem pending_iff (policy : Json.Fields) (i : Item) :
    pending policy i = true ↔
      i.root = false ∧ i.workspace = false ∧ i.link = false ∧ i.source.bundled = false ∧
      i.inert = false ∧ i.disconnected = false ∧ AllowScripts.verdict i.source policy = none := by
  simp [pending,Review.included,and_assoc]

theorem reviewed_skipped (policy : Json.Fields) (i : Item) (value : Bool)
    (h : AllowScripts.verdict i.source policy = some value) :
    pending policy i = false := by
  simp [pending,h]

theorem pending_member (policy : Json.Fields) (xs : List Item) (i : Item)
    (h : i ∈ xs.filter (pending policy)) : i ∈ xs ∧ AllowScripts.verdict i.source policy = none := by
  simp [pending] at h
  exact ⟨h.1, h.2.2⟩

theorem row_absent (i : Item) (events : Json.Fields) :
    row i events = none ↔ events = [] := by
  cases events <;> simp [row]

theorem success_iff (rows : List String) : finish rows = .ok .null ↔ rows = [] := by
  cases rows <;> simp [finish]

theorem strict_code (rows : List String) (e : Error) (h : finish rows = .error e) :
    rows ≠ [] ∧ e.code = "ESTRICTALLOWSCRIPTS" ∧
      e.message = CLI.BuildLog.strictText rows CLI.BuildLog.oneOffHelp := by
  cases rows <;> simp [finish] at h ⊢
  cases h
  simp

end Vnpm.Api.ExecPolicy
