import Vnpm.CLI.Progress

namespace Vnpm.CLI.Spinner

theorem period_positive (unicode : Bool) : 0 < period unicode := by
  cases unicode <;> decide

theorem nonempty (unicode : Bool) : 0 < (frames unicode).length := by
  cases unicode <;> decide

theorem before_start (unicode : Bool) (now begun : Nat) (early : now < begun + 200) :
    step unicode now (start true begun) .tick = ⟨.waiting (begun + 200),"",""⟩ := by
  simp [step,start,delay,Nat.not_le.mpr early]

theorem first_frame (unicode : Bool) (now : Nat) :
    first unicode now = ⟨.active 1 now (now + period unicode),"",if unicode then "⠙" else "\\"⟩ := by
  cases unicode <;> rfl

theorem triggered (unicode : Bool) (now begun : Nat) (due : begun + 200 ≤ now) :
    step unicode now (start true begun) .tick =
      ⟨.active 1 now (now + period unicode),"",if unicode then "⠙" else "\\"⟩ := by
  simp [step,start,delay,due,first_frame]

theorem draw_deadline (unicode : Bool) (now index last : Nat) (advance : Bool) (before : String) :
    (draw unicode now index last advance before).state.next = some (now + period unicode) ∧
      now < now + period unicode :=
  ⟨rfl, Nat.lt_add_of_pos_right (period_positive unicode)⟩

theorem draws_frame (unicode : Bool) (now index last : Nat) (advance : Bool) (before : String) :
    (draw unicode now index last advance before).after ∈ frames unicode := by
  let i := (index + if advance then 1 else 0) % (frames unicode).length
  have h : i < (frames unicode).length := Nat.mod_lt _ (nonempty unicode)
  change (frames unicode)[i]?.getD "" ∈ frames unicode
  rw [List.getElem?_eq_getElem h]
  exact List.getElem_mem h

def State.valid (unicode : Bool) : State → Prop
  | .active n last due => n < (frames unicode).length ∧ last < due
  | _ => True

theorem valid_draw (unicode : Bool) (now index last : Nat) (advance : Bool) (before : String)
    (ordered : last ≤ now) :
    (draw unicode now index last advance before).state.valid unicode := by
  refine ⟨Nat.mod_lt _ (nonempty unicode), ?_⟩
  have positive := period_positive unicode
  split <;> omega

theorem valid_tick (unicode : Bool) (now : Nat) (s : State) (ok : s.valid unicode) :
    (step unicode now s .tick).state.valid unicode := by
  cases s <;> simp only [step, first]
  · split
    · exact valid_draw _ _ _ _ _ _ (Nat.zero_le _)
    · exact ok
  · split
    · exact valid_draw _ _ _ _ _ _ (Nat.zero_le _)
    · exact ok
  · exact ok
  · exact ok

theorem remains (unicode : Bool) (now n last due : Nat)
    (inRange : n < (frames unicode).length) (quick : now < last + period unicode) :
    step unicode now (.active n last due) .write =
      ⟨.active n last (now + period unicode),clear,(frames unicode)[n]⟩ := by
  simp [step,draw,Nat.not_le.mpr quick,Nat.mod_eq_of_lt inRange,List.getElem?_eq_getElem inRange]

theorem increment (unicode : Bool) (now n last due : Nat) (elapsed : last + period unicode ≤ now) :
    (step unicode now (.active n last due) .write).state =
      .active ((n+1) % (frames unicode).length) now (now + period unicode) := by
  simp [step,draw,elapsed]

theorem active_early (unicode : Bool) (now n last due : Nat) (early : now < due) :
    step unicode now (.active n last due) .tick = ⟨.active n last due,"",""⟩ := by
  simp [step,Nat.not_le.mpr early]

theorem rollover (unicode : Bool) (now n last due : Nat)
    (endIndex : n+1 = (frames unicode).length) (late : due ≤ now) :
    (step unicode now (.active n last due) .tick).state =
      .active 0 now (now + period unicode) := by
  simp [step,draw,late,endIndex]

theorem paused_invisible (unicode : Bool) (now : Nat) (event : Event)
    (hidden : event = .tick ∨ event = .write) :
    step unicode now .paused event = ⟨.paused,"",""⟩ := by
  rcases hidden with rfl | rfl <;> rfl

theorem pause_restart (unicode : Bool) (a b n last due : Nat) :
    let r := step unicode a (.active n last due) .pause
    r.before = clear ∧ r.state.next = none ∧ step unicode b r.state .resume = first unicode b :=
  ⟨rfl,rfl,rfl⟩

theorem closed (unicode : Bool) (now : Nat) (event : Event) :
    step unicode now .closed event = ⟨.closed,"",""⟩ := by
  cases event <;> rfl

theorem shutdown (unicode : Bool) (now : Nat) (s : State) :
    (step unicode now s .close).state.next = none ∧
      ((step unicode now s .close).before = clear ↔ ∃ n last due, s = .active n last due) := by
  cases s <;> simp [step,State.next,State.erase,clear]

end Vnpm.CLI.Spinner

namespace Vnpm.CLI.Progress

theorem repaint_exact (unicode : Bool) :
    repaint unicode = (if unicode then "⠙" else "\\") ++ "\x1b[1G\x1b[0K" := by
  cases unicode <;> rfl

end Vnpm.CLI.Progress
