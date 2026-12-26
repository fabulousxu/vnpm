import Vnpm.Commands.Fund

namespace Vnpm.Graph.Funding

theorem valid_sources (raw value : Json) (h : value ∈ sources raw) :
    http ((normalizeOne value).text "url") = true := by
  unfold sources at h
  split at h <;> exact (List.mem_filter.mp h).2

theorem count_step (before after : Progress) (pkg : Json)
    (h : before.track pkg = some after) :
    after.count = before.count + if valid (pkg.get "funding") then 1 else 0 := by
  simp only [Progress.track,Progress.visit] at h
  split at h
  · contradiction
  · cases h
    rfl

theorem track_once (before after : Progress) (pkg : Json)
    (h : before.track pkg = some after) :
    after.track pkg = none := by
  simp only [Progress.track,Progress.visit] at h
  split at h
  · contradiction
  · cases h
    simp [Progress.track,Progress.visit]

end Vnpm.Graph.Funding

namespace Vnpm.Fund

theorem choice_valid (options : List Json) (which : Option Nat) (chosen : Json)
    (h : choose options which = some chosen) : chosen ∈ options := by
  cases which with
  | none =>
    simp only [choose] at h
    split at h
    · exact List.mem_of_mem_head? h
    · contradiction
  | some v =>
    cases v with
    | zero => contradiction
    | succ i => exact List.mem_of_getElem? h

theorem selection_valid (raw : Json) (which : Option Nat) (chosen : Json)
    (h : choose (Graph.Funding.sources raw) which = some chosen) :
    Graph.Funding.http ((Graph.Funding.normalizeOne chosen).text "url") = true :=
  Graph.Funding.valid_sources raw chosen (choice_valid _ _ _ h)

theorem viewer_error {ε : Type} (cfg : Config.Layers) (arg : String) (which : Option Nat)
    (pkg : Json) (notice : String) (launch : String → String → Except ε CLI.Result)
    (selected : Json) (error : ε)
    (chosen : choose (Graph.Funding.sources (pkg.get "funding")) which = some selected)
    (failed : launch (selected.text "url") (title selected) = .error error) :
    presentWith cfg arg which pkg notice launch = .error error := by
  have mem := choice_valid _ _ _ chosen
  have nonempty : (Graph.Funding.sources (pkg.get "funding")).isEmpty = false :=
    List.isEmpty_eq_false_iff.mpr (List.ne_nil_of_mem mem)
  simp [presentWith, nonempty, chosen, failed]
  <;> rfl

end Vnpm.Fund

namespace Vnpm.Registry.SourcePolicy

theorem non_root (policy : String) : allowed policy false = true ↔ policy = "all" := by
  simp [allowed]

theorem none_denied (root : Bool) : allowed "none" root = false := by
  simp [allowed]

end Vnpm.Registry.SourcePolicy
