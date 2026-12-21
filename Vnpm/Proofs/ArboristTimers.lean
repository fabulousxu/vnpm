import Vnpm.Arborist.Timers
import Vnpm.Resolver.Ideal

namespace Vnpm.Resolver.Ideal

theorem seeds_iff (targets : List String) (loc : String) :
    loc ∈ seeds targets ↔ loc = "" ∨ loc ∈ targets := by
  simp [seeds]

end Vnpm.Resolver.Ideal

namespace Vnpm.Arborist.Timers

theorem already_started {active : Active} {key : String} {t : Nat}
    (running : active.lookup key = some t) (now : Nat) :
    start active key now = .error ("conflicting timer! " ++ key) := by
  simp [start, running]

theorem started {active next : Active} {key : String} {now : Nat}
    (ok : start active key now = .ok next) :
    active.lookup key = none ∧ next = active ++ [(key,now)] ∧ next.lookup key = some now := by
  cases h : active.lookup key <;> simp [start, h] at ok
  subst next
  simp [List.lookup_append, h]

theorem absent {active : Active} {key : String} (empty : active.lookup key = none) (now : Nat) :
    stop active key now = .error ("timer not started! " ++ key) := by
  simp [stop, empty]
  rfl

theorem monotone {active : Active} {key : String} {startedAt : Nat}
    (running : active.lookup key = some startedAt) (now : Nat) (backward : now < startedAt) :
    stop active key now = .error ("clock moved backwards! " ++ key) := by
  simp [stop, running, backward]
  rfl

theorem stopped {active next : Active} {key : String} {now elapsed : Nat}
    (ok : stop active key now = .ok (elapsed,next)) :
    (∃ t, active.lookup key = some t ∧ now = t + elapsed) ∧
    next = active.filter (·.1 != key) ∧ next.lookup key = none := by
  cases h : active.lookup key with
  | none => simp [absent h] at ok
  | some t =>
    by_cases lt : now < t
    · rw [monotone h now lt] at ok
      contradiction
    simp [stop,h,lt,pure,Except.pure] at ok
    obtain ⟨rfl,rfl⟩ := ok
    refine ⟨⟨t,rfl,by omega⟩,rfl,?_⟩
    apply List.lookup_eq_none_iff.mpr
    intro pair mem
    simpa [ne_comm] using (List.mem_filter.mp mem).2

theorem round_trip {active next : Active} {key : String} {now : Nat}
    (ok : start active key now = .ok next) (later : Nat) (order : now ≤ later) :
    stop next key later = .ok (later - now, active) := by
  obtain ⟨empty,rfl,found⟩ := started ok
  have others : active.filter (·.1 != key) = active := by
    apply List.filter_eq_self.mpr
    intro p mem
    simpa [ne_comm] using List.lookup_eq_none_iff.mp empty p mem
  simp only [stop, found, List.filter_append, others]
  simp [Nat.not_lt.mpr order]
  rfl

end Vnpm.Arborist.Timers
