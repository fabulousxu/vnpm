import Vnpm.Arborist.Printable
import Vnpm.Arborist.Log
import Vnpm.Arborist.Save
import Vnpm.Proofs.LockSave

namespace Vnpm.Arborist

theorem Log.silent_absent (level : Log.Level) (force : Bool) :
    Log.visible "silent" level force = false := by
  simp [Log.visible]

theorem Log.forced_visible (name : String) (notSilent : name ≠ "silent") :
    Log.visible name .info true = true := by
  simp [Log.visible, notSilent]

theorem Log.quiet (level : Log.Level) :
    Log.visible "warn" level false = true ↔ level = .warn ∨ level = .error := by
  cases level <;> decide

theorem Options.checked_lock {o : Options} {lock : Lockfile.Options} (ok : o.check = .ok lock) :
    lock.hidden = false ∧
      ((o.arb.get "lockfileVersion" = .null ∧ lock.requested = none) ∨
       ∃ v ∈ [1, 2, 3], o.arb.get "lockfileVersion" = .num (v : Nat) ∧ lock.requested = some v) := by
  unfold check at ok
  simp only [bind, Except.bind, pure, Except.pure, throw] at ok
  split at ok
  · contradiction
  split at ok
  · contradiction
  split at ok
  · contradiction
  split at ok
  · cases ok; exact ⟨rfl, .inl ⟨by assumption, rfl⟩⟩
  · rename_i n eq
    split at ok
    · subst n; cases ok; exact ⟨rfl, .inr ⟨1, by decide, eq, rfl⟩⟩
    split at ok
    · subst n; cases ok; exact ⟨rfl, .inr ⟨2, by decide, eq, rfl⟩⟩
    split at ok
    · subst n; cases ok; exact ⟨rfl, .inr ⟨3, by decide, eq, rfl⟩⟩
    contradiction
  · contradiction

theorem Printable.revisit (ctx : Printable.Context) (n : Graph.Node) (level fuel : Nat)
    (seen : Graph.Locations) (already : seen.contains n.location) :
    Printable.node ctx n level seen (fuel+1) = .ok (Printable.brief n level, seen) := by
  rw [Printable.node]
  simp only [already, ↓reduceIte]
  rfl

namespace Save

theorem no_save (cmd : Command) (cached : Bool) :
    targets cmd false false cached = [] := by
  cases cmd <;> rfl

theorem project_iff (cmd : Command) (save hidden cached : Bool) :
    Target.project ∈ targets cmd save hidden cached ↔
      save ∧ (cmd = .virtual ∨ (cmd = .actual ∧ cached = false)) := by
  cases cmd <;> cases save <;> cases hidden <;> cases cached <;> decide

theorem hidden_iff (cmd : Command) (save hidden cached : Bool) :
    Target.hidden ∈ targets cmd save hidden cached ↔
      cmd = .actual ∧ (hidden ∨ (save ∧ cached)) := by
  cases cmd <;> cases save <;> cases hidden <;> cases cached <;> decide

theorem planned_project {o : Options} {cmd : Command} {cached : Bool}
    (found : Target.project ∈ plan o cmd cached) :
    o.flag "save" ∧ (cmd = .virtual ∨ (cmd = .actual ∧ cached = false)) :=
  (project_iff ..).mp found

open Lockfile

theorem rebuild_options {s result : State} {input : Rebuild.Input}
    (ok : Rebuild.rebuild s input = .ok result) : result.options = s.options := by
  unfold Rebuild.rebuild at ok
  simp only [bind, Except.bind, pure, Except.pure] at ok
  split at ok
  · split at ok
    · cases ok; rfl
    split at ok
    · split at ok
      · contradiction
      · cases ok; rfl
    · cases ok; rfl
  · contradiction

theorem destination {s result : State} {tree : Graph.Tree} {target : Target}
    (ok : rebuild tree s target = .ok result) : result.options.filename = target.file := by
  unfold rebuild at ok
  rw [rebuild_options ok]
  cases target <;> rfl

theorem hidden_projection {s result : State} {tree : Graph.Tree}
    (ok : rebuild tree s .hidden = .ok result) :
    (commit result).get? "lockfileVersion" = some (.num 3) ∧
    (commit result).get? "dependencies" = none ∧
    ((commit result).get "packages").get? "" = none := by
  unfold rebuild at ok
  have h : result.options.hidden := by rw [rebuild_options ok]; rfl
  obtain ⟨ver, fields⟩ := hidden_fields h
  rw [version_written, ver]
  exact ⟨rfl, fields⟩

end Save
end Vnpm.Arborist
