import Vnpm.Package.Extensions
import Vnpm.Proofs.Object
import Vnpm.Resolver.ExtensionRules

namespace Vnpm.Package.Extensions

theorem rule_identity (rule : Rule) (name version : String) (h : rule.accepts name version = true) :
    rule.name = name := by
  simp [Rule.accepts] at h
  exact h.1

theorem selected_iff (table : Table) (name version : String) (r : Rule) :
    table.select name version = .ok (some r) ↔ table.hits name version = [r] := by
  unfold Table.select
  cases h : table.hits name version with
  | nil => simp [pure, Except.pure]
  | cons first rest =>
    cases rest <;> simp [pure, Except.pure, throw, throwThe, MonadExceptOf.throw]

theorem unique_match (table : Table) (name version : String) (r : Rule)
    (ok : table.select name version = .ok (some r)) (other : Rule)
    (member : other ∈ table.rules) (matchesName : other.accepts name version = true) :
    other = r := by
  have hit : other ∈ table.hits name version := List.mem_filter.mpr ⟨member, matchesName⟩
  simpa [(selected_iff table name version r).mp ok] using hit

theorem no_overwrite (pkg result spec : Json) (key field name : String)
    (ok : insertNormal pkg key field name spec = .ok result) :
    existing pkg name = none ∧ (result.get field).get? name = some spec := by
  cases h : existing pkg name with
  | some old => simp [insertNormal, h, throw, throwThe, MonadExceptOf.throw, Functor.map, Except.map] at ok
  | none =>
    simp [insertNormal, h, pure, Except.pure] at ok
    subst result
    simp [Json.get, Json.get_set]

theorem keep_other (pkg result spec : Json) (key field name other : String)
    (different : other ≠ field) (ok : insertNormal pkg key field name spec = .ok result) :
    result.get? other = pkg.get? other := by
  have h := (no_overwrite _ _ _ _ _ _ ok).1
  simp [insertNormal, h, pure, Except.pure] at ok
  subst result
  exact Json.get_set_other different _ _

private theorem retain (xs : Json.Fields) (name : String) (missing : name ∉ xs.map Prod.fst) (obj : Json) :
    (xs.foldl (fun o p => o.set p.1 p.2) obj).get? name = obj.get? name := by
  induction xs generalizing obj with
  | nil => rfl
  | cons p xs ih =>
    simp only [List.map_cons, List.mem_cons, not_or] at missing
    rw [List.foldl_cons, ih missing.2, Json.get_set_other missing.1]

theorem preserve_metadata (prior : Json.Fields) (data : Json) (name : String)
    (missing : name ∉ data.fields.map Prod.fst) :
    (overlay (.obj prior) data).get? name = (Json.obj prior).get? name :=
  retain _ _ missing _

end Vnpm.Package.Extensions

namespace Vnpm.Resolver.ExtensionRules

open Graph Package.Extensions

theorem stale_nonproject (t : Table) (n : Node) (changed : stale t n = true) :
    n.isRoot = false ∧ n.workspace = false ∧ n.isTop = false ∧
    (n.extensionApplied.isSome = true ∨ t.wouldMatch n.packageName n.version = true) := by
  simpa [stale, and_assoc] using changed

theorem same_hash (tree : Tree) (table : Table) (lock : Lockfile.State) (hash : Option String)
    (same : lock.extensions = hash.map Json.str) :
    refresh tree table lock hash = .ok tree := by
  cases hash <;> simp [refresh, same, sameHash, pure, Except.pure]

end Vnpm.Resolver.ExtensionRules
