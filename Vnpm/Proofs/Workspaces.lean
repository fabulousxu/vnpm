import Vnpm.Config.Workspaces
import Vnpm.Proofs.WorkspacePattern
import Vnpm.Proofs.PackageOrder

namespace Vnpm.Workspaces

theorem validate_unique {members result : List Member} (h : validate members = .ok result) :
    result = members ∧ (result.map Member.name).Nodup := by
  unfold validate at h
  split at h
  · rename_i unique
    cases h
    exact ⟨rfl, unique⟩
  · contradiction

theorem grouped_sound {plan : DiskPlan} {paths : List String} {path : String}
    (h : path ∈ plan.grouped paths) : path ∈ paths ∧ plan.includes path := by
  obtain ⟨_, _, included⟩ := List.mem_flatMap.mp (List.mem_eraseDups.mp h)
  exact List.mem_filter.mp (List.mem_filter.mp included).1

theorem grouped_iff (plan : DiskPlan) (paths : List String) (path : String) :
    path ∈ plan.grouped paths ↔ path ∈ paths ∧ plan.includes path ∧
      ∃ rules ∈ plan.groups, Pattern.orderedBy rules path := by
  simp only [DiskPlan.grouped, List.mem_eraseDups, List.mem_flatMap, List.mem_filter]
  grind

theorem grouped_ranked (plan : DiskPlan) (paths ordered : List String) (rows : List (List Nat))
    (ok : Archive.PackageOrder.applyRanks .workspace paths rows = some ordered) (path : String) :
    path ∈ plan.grouped ordered ↔ path ∈ plan.grouped paths := by
  have perm := Archive.PackageOrder.ranked_perm _ _ _ _ ok
  rw [grouped_iff, grouped_iff, perm.mem_iff]

theorem grouped_no_modules {plan : DiskPlan} {paths : List String} {path : String}
    (h : path ∈ plan.grouped paths) :
    "node_modules" ∉ Pattern.split path ∧ ".." ∉ Pattern.split path := by
  have hit := (grouped_sound h).2
  simp [DiskPlan.includes] at hit
  grind

theorem grouped_success {plan : DiskPlan} {paths : List String} {path : String}
    (h : path ∈ plan.grouped paths) :
    Pattern.directory plan.initial path ∧ Pattern.ignores plan.negative path = false := by
  have hit := (grouped_sound h).2
  simp [DiskPlan.includes] at hit
  grind

theorem token_partial (state : Pattern.State) (names : List String)
    (ordinary : state.all (· != .recursive)) :
    Pattern.prefixMatch names state ↔ Pattern.agrees state names ∧ names.length ≤ state.length := by
  have same : state.takeWhile (· != .recursive) = state := by
    induction state with
    | nil => rfl
    | cons x xs ih =>
      simp only [List.all_cons, Bool.and_eq_true] at ordinary
      simp [ordinary.1, ih ordinary.2]
  simp [Pattern.prefixMatch, same]

theorem visible_tail (names : List String) (tail : Pattern.State)
    (ordinary : names.all Pattern.visible) : Pattern.partialTail names tail := by
  simp [Pattern.partialTail, ordinary]

theorem directory_after (states : List Pattern.State) (names : List String) (name : String) :
    Pattern.acceptsDirectory ((names ++ [name]).foldl Pattern.step states) ↔
      (∃ s ∈ names.foldl Pattern.step states, [] ∈ Pattern.advance name s) ∨
      (∃ s ∈ names.foldl Pattern.step states, [.recursive] ∈ Pattern.advance name s) := by
  simp [Pattern.acceptsDirectory, Pattern.step_iff]

theorem pruned_suffix {states : List Pattern.State} {names : List String}
    (stopped : names.foldl Pattern.step states = []) (more : List String) :
    Pattern.acceptsDirectory ((names ++ more).foldl Pattern.step states) = false := by
  simp [List.foldl_append, stopped, Pattern.no_resurrection, Pattern.acceptsDirectory]

theorem order_sound {patterns : Patterns} {paths : List String} {path : String}
    (h : path ∈ patterns.order paths) :
    path ∈ paths ∧ patterns.includes path := by
  obtain ⟨member, hit⟩ := grouped_sound h
  obtain ⟨_,inSorted,rfl⟩ := List.mem_map.mp member
  obtain ⟨_,inInput,rfl⟩ := List.mem_map.mp (List.mem_mergeSort.mp inSorted)
  exact ⟨inInput,hit⟩

theorem promote_iff {localDir root : String} {members : List Member} :
    promote localDir root members = some root ↔ ∃ m ∈ members, m.path = localDir := by
  simp [promote]

theorem explicit_prefix_disables {cfg : Config.Layers} {value : Config.Value}
    (h : cfg.read .cli "prefix" = some value) : enabled cfg = false := by
  simp [enabled, h]

end Vnpm.Workspaces
