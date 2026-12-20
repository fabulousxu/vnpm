import Vnpm.Install.Ci
import Vnpm.Install.Options

namespace Vnpm.Install.Ci

theorem accepted_iff (entry : Item) (old : Option Item) :
    issue old entry = [] ↔
    ∃ lock, old = some lock ∧ lock.version = entry.version ∧ (lock.patchKey == entry.patchKey) = true := by
  cases old with
  | none => simp [issue]
  | some lock =>
    by_cases v : lock.version = entry.version <;>
      cases h : lock.patchKey == entry.patchKey <;> simp [issue, h, v]

theorem inventory_iff (locked : Graph.Map Item) (ideal : List Item) :
    inventory locked ideal = [] ↔ ∀ n ∈ ideal,
      ∃ lock, locked[n.location]? = some lock ∧ lock.version = n.version ∧ (lock.patchKey == n.patchKey) = true := by
  simp [inventory, List.flatMap_eq_nil_iff, accepted_iff]

theorem invalid_blocks_cleanup (errors : List String) (dry : Bool) (paths : List String)
    (invalid : errors ≠ []) : cleanup errors dry paths = .error (unsynced errors) := by
  simp [cleanup, invalid]

theorem dry_no_cleanup (errors paths targets : List String)
    (ok : cleanup errors true paths = .ok targets) : targets = [] := by
  unfold cleanup at ok
  split at ok <;> simp_all

theorem cleanup_requires_match (state : Lockfile.State) (locked ideal : Graph.Tree)
    (p : Resolver.Patches.Plan) (hash : Option String)
    (file : Except Graph.Error (Option String)) (dry : Bool) (paths targets : List String)
    (ok : cleanup (validate state locked ideal p hash file) dry paths = .ok targets) :
    compareTrees locked ideal p = [] ∧ file.isOk = true := by
  unfold cleanup at ok
  split at ok
  · contradiction
  rename_i h
  cases file <;> simp [validate] at h ⊢
  exact ⟨h.1, rfl⟩

theorem ci_disables_save (cfg : Config.Layers) : save cfg "ci" = false := by
  simp [save]

theorem ci_requires_lock (loaded : Runtime.Loaded) : (input loaded "ci").useLock = true := by
  simp [input]

theorem ci_never_loads_module (loaded : Runtime.Loaded) :
    (input loaded "ci").graph.extension.ignore = true := by
  simp [input]

end Vnpm.Install.Ci
