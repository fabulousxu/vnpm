import Vnpm.Archive.GitModules
import Vnpm.Proofs.GitSource
import Vnpm.Proofs.GitRemote

namespace Vnpm.Package.GitModule

open GitRemote

theorem same_origin {parent child : Endpoint} {url : String}
    (ok : remote parent url = some child) :
    parent.transport = child.transport ∧ parent.authority = child.authority ∧
      admissible child = true := by
  simp [remote, Option.bind_eq_some_iff, guard] at ok
  have eq : ∀ a b : Protocol, (a == b) = true → a = b := by
    intro a b
    cases a <;> cases b <;> decide
  exact ⟨eq _ _ ok.2.1, ok.2.2, (parsedWith ok.1).2.1⟩

theorem remote_only {parent : Endpoint} {child : Origin} {url : String}
    (ok : resolve (.remote parent) url = some child) :
    ∃ target, child = .remote target ∧ parent.transport = target.transport ∧
      parent.authority = target.authority ∧ admissible target = true := by
  simp [resolve, Option.bind_eq_some_iff, guard] at ok
  obtain ⟨_, target, chosen, rfl⟩ := ok
  exact ⟨target, rfl, same_origin chosen⟩

theorem disk_only {anchor dir url : String} {child : Origin}
    (ok : resolve (.disk anchor dir) url = some child) :
    ∃ path, child = .disk anchor path ∧ anchor ≠ "/" ∧
      path.startsWith (anchor ++ "/") = true ∧ supported (path.drop 1).toString = true := by
  simp [resolve, Option.bind_eq_some_iff, guard, validDisk] at ok ⊢
  obtain ⟨_, path, _, valid, rfl⟩ := ok
  exact ⟨path, rfl, valid.2⟩

end Vnpm.Package.GitModule

namespace Vnpm.Archive.GitModules

open Package.GitModule GitTree

theorem planned {origin : Origin} {mount : String} {urls : Mapping} {item : Link} {child : Child}
    (ok : plan origin mount urls item = some child) :
    child.commit = item.hash ∧ child.mount = Graph.Location.join mount item.path ∧
      supported child.mount = true ∧
      ∃ url, urls[item.path]? = some url ∧ resolve origin url = some child.origin := by
  simp [plan, Option.bind_eq_some_iff, guard] at ok
  grind

theorem selected {subdir mount : String} {pack : Bool} {input output : Blob}
    (ok : select subdir mount pack input = some output) :
    contained output.name = true ∧ (pack = false → output.name = "package.json") ∧
      output.hash = input.hash ∧ output.size = input.size ∧ output.mode = input.mode := by
  simp [select, Option.bind_eq_some_iff, guard] at ok
  obtain ⟨name, src, allowed, rfl⟩ := ok
  have safe := (relative_safe _ _ _ src).1
  grind

theorem accounted {left next : Balance} {bytes modules : Nat}
    (ok : left.reserve bytes modules = some next) :
    left.bytes = next.bytes + bytes ∧ left.modules = next.modules + modules := by
  unfold Balance.reserve at ok
  split at ok
  · rename_i h
    simp at h ok
    subst next
    simp
    omega
  · contradiction

theorem exhausted (left : Balance) (bytes modules : Nat) :
    left.reserve bytes modules = none ↔ left.bytes < bytes ∨ left.modules < modules := by
  simp [Balance.reserve]
  omega

end Vnpm.Archive.GitModules
