import Vnpm.Graph.Outdated

namespace Vnpm.Registry.ReleasePolicy

theorem exemption_iff (name : String) (rules : List String) :
    exempt name rules = true ↔ name.isEmpty = false ∧ ∃ p ∈ rules, matchesName p name = true := by
  simp [exempt]

theorem keep_cutoff (cfg : Config.Layers) (name : String) (now : Int) (node : String)
    (h : ∀ p ∈ patterns cfg, matchesName p name = false) :
    (options cfg name now node).before = cutoff cfg now := by
  have e : exempt name (patterns cfg) = false := by
    apply Bool.eq_false_iff.mpr
    intro matched
    have := (exemption_iff ..).mp matched
    obtain ⟨_, p, hp, hm⟩ := this
    simp [h p hp] at hm
  simp [options, e]

end Vnpm.Registry.ReleasePolicy

namespace Vnpm.Graph.Outdated

open Registry

theorem prod_filter (flags : Flags) (kind : Kind) (installed : Bool) :
    omitted flags [.text "prod"] kind installed = true ↔ installed = false ∧ kind = .prod := by
  simp [omitted]

theorem dev_peer_filter (flags : Flags) (kind : Kind) (installed : Bool) :
    omitted flags [.text "dev",.text "peer"] kind installed = true ↔
      flags.dev = true ∨ flags.peer = true := by
  simp [omitted]

theorem inventory_permutation (tree : Tree) : List.Perm (inventory tree) tree.order := by
  simp only [inventory, List.partition_eq_filter_filter]
  exact List.perm_append_comm.trans
    (List.filter_append_perm (fun loc => (tree.node? loc).any (·.workspace)) tree.order)

theorem current_iff (current : Option String) (wanted latest : String) :
    reportable current wanted latest = false ↔
      current = some wanted ∧ wanted.isEmpty = false ∧ wanted = latest := by
  simp only [reportable, Bool.or_eq_false_iff, bne_eq_false_iff_eq]
  constructor
  · rintro ⟨⟨h, rfl⟩, rfl⟩
    exact ⟨rfl, h, rfl⟩
  · rintro ⟨rfl, h, rfl⟩
    exact ⟨⟨h, rfl⟩, rfl⟩

theorem row_sound (item : Subject) (doc : Json) (opts : Pick.Options) (row : Row)
    (h : compareVersions item doc opts = .ok (some row)) :
    row.toSubject = item ∧ reportable item.current row.wanted row.latest = true ∧
    ∃ w l, Pick.pick doc item.expected opts = .ok w ∧ Pick.pick doc "*" opts = .ok l ∧
      row.wanted = w.text "version" ∧ row.latest = l.text "version" := by
  cases hw : Pick.pick doc item.expected opts with
  | error => simp [compareVersions, hw, bind, Except.bind] at h
  | ok w =>
    cases hl : Pick.pick doc "*" opts with
    | error => simp [compareVersions, hw, hl, bind, Except.bind] at h
    | ok l =>
      cases hr : reportable item.current (w.text "version") (l.text "version") <;>
        simp [compareVersions, hw, hl, hr, bind, Except.bind, pure, Except.pure] at h
      subst row
      exact ⟨rfl, hr, w, l, rfl, rfl, rfl, rfl⟩

theorem sorting_preserves (rows : List Row) : (sorted rows).Perm rows :=
  List.mergeSort_perm _ _

end Vnpm.Graph.Outdated
