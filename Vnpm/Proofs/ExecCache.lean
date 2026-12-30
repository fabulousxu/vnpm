import Vnpm.Exec.Cache
import Vnpm.Runtime.CacheLock
import Vnpm.Proofs.ExecCommand
import Vnpm.Proofs.NameOrder
import Vnpm.Proofs.Object

namespace Vnpm.Exec

open Config Graph

theorem added_iff (tree : Tree) (needs : List Need) (s : String) :
    s ∈ additions tree needs ↔ ∃ n ∈ needs, lookup tree n = none ∧ n.source = s := by
  simp only [additions,List.mem_filterMap]
  apply exists_congr
  intro n
  cases lookup tree n <;> simp

theorem cached_executable {args cmd : List String} {n : Node}
    (ok : cacheArgs args true (some n) = .ok cmd) :
    cmd.tail = args.tail ∧ (∃ name body, cmd.head? = some name ∧
      (name,body) ∈ (n.pkg.get "bin").fields) :=
  preserves_tail (pkg := n.pkg) ok

theorem cached_ambiguous {args : List String} {n : Node} (missing : bin n.pkg = none) :
    cacheArgs args true (some n) = .error ⟨"","could not determine executable to run"⟩ := by
  simp [cacheArgs,substitute,missing]
  rfl

theorem no_swap (args : List String) (found : Option Node) :
    cacheArgs args false found = .ok args := by simp [cacheArgs]

/-- Rank replies can only permute existing spellings. In particular
    no duplicate disappears and the host cannot substitute a package. -/
theorem ranked_input (xs : List String) (ranks : Option NameOrder.Table) (text : String)
    (ok : rankedKey xs ranks = some text) :
    ∃ ys, ys.Perm xs ∧ cacheText ys = text := by
  unfold rankedKey at ok
  split at ok
  · cases sorted : NameOrder.sortBy? ranks xs id with
    | none => simp [sorted] at ok
    | some ys =>
      simp [sorted] at ok
      exact ⟨ys,NameOrder.perm ranks xs ys id sorted,ok⟩
  · exact ⟨_,Collate.sortBy_perm xs id,Option.some.inj ok⟩

theorem ranked_missing (xs : List String) (needed : needsRanks xs) :
    rankedKey xs none = none := by
  have nonascii : NameOrder.printable xs = false := by
    simp [needsRanks] at needed
    exact needed.2
  simp [rankedKey,needed,NameOrder.sortBy?,guard,nonascii]

theorem ranked_order (xs : List String) (t : NameOrder.Table) (text : String)
    (needed : needsRanks xs) (ok : rankedKey xs (some t) = some text) :
    ∃ ys, cacheText ys = text ∧ ys.Perm xs ∧
      (ys.Pairwise fun a b => ∃ x y, t[a]? = some x ∧ t[b]? = some y ∧ Archive.PackageOrder.before x y) ∧
      (∀ a b r, [a,b].Sublist xs → t[a]? = some r → t[b]? = some r → [a,b].Sublist ys) := by
  rw [rankedKey,ite_eq_left needed] at ok
  cases sorted : NameOrder.sortBy? (some t) xs id with
  | none => simp [sorted] at ok
  | some ys =>
    simp [sorted] at ok
    exact ⟨ys,ok,NameOrder.perm _ _ _ _ sorted,NameOrder.ordered t id sorted,
      fun _ _ _ prior ra rb => NameOrder.stable t id sorted prior ra rb⟩

theorem keep_package_order (args : List String) (pkg : Json) :
    (cacheRecord args pkg).get "_npx" =
      .obj [("packages", .arr (args.map Json.str))] := by
  simp [cacheRecord,Json.get,Json.get_set]

theorem refused (x : String) (xs : List String) (tty ci : Bool) :
    consent (x :: xs) (some false) tty ci = .cancel := by simp [consent]

theorem ask_iff (xs : List String) (yes : Option Bool) (tty ci : Bool) :
    consent xs yes tty ci = .ask ↔ xs ≠ [] ∧ yes = none ∧ tty ∧ !ci := by
  cases xs <;> cases yes <;> simp [consent] <;> split <;> simp_all

theorem cache_hit (yes : Option Bool) (tty ci : Bool) :
    consent [] yes tty ci = .proceed := by simp [consent]

theorem private_install (cfg : Layers) (self : Bool) :
    let selected := cacheOptions cfg self
    selected.flag "dry-run" = false ∧ selected.flag "package-lock-only" = false ∧
    selected.isGlobal = false ∧ selected.flag "save" = true := by
  exact ⟨rfl,rfl,rfl,rfl⟩

theorem own_link (cfg : Layers) :
    (cacheOptions cfg true).flag "install-links" = false ∧
    (cacheOptions cfg true).string "allow-directory" = "all" := by exact ⟨rfl,rfl⟩

end Vnpm.Exec

namespace Vnpm.Runtime.CacheLock

theorem stale_age {now : Int} {t : UInt64} (h : stale now t) :
    t ≠ 0 ∧ 60000000000 < now * 1000000 - ((t.toNat : Int) - 1) := by
  simp [stale,Exec.Lease.expired] at h
  exact ⟨h.1,by omega⟩

theorem require_stamp (t curr : UInt64) :
    owned t curr ↔ t ≠ 0 ∧ curr = t := by
  simp only [owned,Bool.and_eq_true,bne_iff_ne,beq_iff_eq]
  rw [eq_comm (a := curr)]

end Vnpm.Runtime.CacheLock
