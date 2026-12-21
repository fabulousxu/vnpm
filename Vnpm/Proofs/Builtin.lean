import Vnpm.Install.Builtin

namespace Vnpm.Install.Builtin

open Config Graph

theorem only_builtin {cfg : Layers} {tree : Tree} {plan : Diff.Plan} {data : String}
    (ok : payload cfg tree plan = some data) :
    tree.opts.global = true ∧ plan.selected.all (·.contains slot) = true ∧
    (tree.node? slot).isSome = true ∧
    ∃ raw, (cfg.atSource .builtin).raw = some raw ∧ content raw = data := by
  simp [payload] at ok
  grind

theorem read_failed {cfg : Layers} (tree : Tree) (plan : Diff.Plan)
    (missing : (cfg.atSource .builtin).raw = none) : payload cfg tree plan = none := by
  simp [payload, missing]

theorem local_tree {tree : Tree} (cfg : Layers) (plan : Diff.Plan)
    (localTree : tree.opts.global = false) : payload cfg tree plan = none := by
  simp [payload, localTree]

theorem filtered {plan : Diff.Plan} (cfg : Layers) (tree : Tree)
    (excluded : plan.selected.all (·.contains slot) = false) : payload cfg tree plan = none := by
  simp [payload, excluded]

theorem independent (cfg : Layers) (tree : Tree) (plan : Diff.Plan)
    (src : Source) (layer : Layer) (other : src ≠ .builtin) :
    payload (cfg.set src layer) tree plan = payload cfg tree plan := by
  simp [payload, Layers.set, Ne.symm other]

theorem owner_scope {base actual dir : String} {tree : Tree} {node : Node} {allowed : List String}
    (ok : owner? base tree node actual allowed = some dir) :
    GlobalLayout.top base tree node = true ∧ node.location = slot ∧ dir = actual ∧
      (dir = node.path ∨ (node.isLink = true ∧ node.realpath = dir ∧ dir ∈ allowed)) := by
  unfold owner? at ok
  split at ok
  · contradiction
  · rename_i valid
    simp at valid
    split at ok
    · simp at ok; grind
    · split at ok
      · rename_i link
        simp at ok link
        grind
      · contradiction

theorem target_scope {base actual path : String} {tree : Tree} {allowed : List String}
    (ok : target? base tree actual allowed = some path) :
    path = Path.absolute actual "npmrc" ∧
    (actual = Path.absolute base ("lib/" ++ slot) ∨ actual ∈ allowed) := by
  unfold target? at ok
  cases h : tree.node? slot with
  | none => simp [h] at ok
  | some n =>
    cases selected : owner? base tree n actual allowed with
    | none => simp [h,selected] at ok
    | some dir =>
      simp [h, selected] at ok
      obtain ⟨top, loc, rfl, branches⟩ := owner_scope selected
      refine ⟨ok.symm, ?_⟩
      rcases branches with direct | link
      · left
        simp [GlobalLayout.top] at top
        exact direct.trans (loc ▸ top.2)
      · exact .inr link.2.2

theorem redirected {base actual : String} {tree : Tree} {allowed : List String}
    (foreign : actual ≠ Path.absolute base ("lib/" ++ slot))
    (notRequested : actual ∉ allowed) :
    target? base tree actual allowed = none := by
  cases selected : target? base tree actual allowed with
  | none => rfl
  | some path => exact False.elim ((target_scope selected).2.elim foreign notRequested)

end Vnpm.Install.Builtin
