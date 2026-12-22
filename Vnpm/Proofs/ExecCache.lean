import Vnpm.Exec.Cache
import Vnpm.Runtime.CacheLock
import Vnpm.Proofs.ExecCommand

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
