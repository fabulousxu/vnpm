import Vnpm.Package.Init.Prompt

namespace Vnpm.Package.License

theorem State.step_depth {s t : State} {a b : Nat} {token : String}
    (h : s.step a token = some (t, b)) : a ≤ b + 1 := by
  unfold step at h
  split at h <;> simp [guard, failure] at h <;> grind

theorem scan_depth {text : String} {s : State} {depth fuel : Nat}
    (ok : scan text s depth fuel) : depth < fuel := by
  induction fuel generalizing text s depth with
  | zero => simp [scan] at ok
  | succ fuel ih =>
    rw [scan] at ok
    simp only [Id.run, pure] at ok
    split at ok
    · simp at ok
      omega
    · split at ok
      · split at ok
        · rename_i _ _ step
          have bound := State.step_depth step
          have enough := ih ok
          omega
        · contradiction
      · contradiction

end Vnpm.Package.License

namespace Vnpm.Package.Init.Prompt

theorem save_iff (pkg : Json) (response : Option String) (out : Json) :
    save? pkg response = some out ↔ ∃ answer, response = some answer ∧
      answer.toLower.startsWith "y" ∧ ordered pkg = out := by
  cases response <;> simp [save?, guard, failure]
  split <;> simp_all

theorem valid_name {q : Question} {answer value : String} (name : q.key = "name")
    (ok : q.validate answer = .ok value) : Name.validNew value := by
  unfold Question.validate at ok
  simp only [name] at ok
  generalize (if answer.isEmpty then q.fallback else answer) = entered at ok
  split at ok <;> cases ok <;> simp_all

theorem valid_version {q : Question} {answer value : String} (version : q.key = "version")
    (ok : q.validate answer = .ok value) : (SemVer.valid value).isSome := by
  unfold Question.validate at ok
  simp only [version] at ok
  generalize (if answer.isEmpty then q.fallback else answer) = entered at ok
  split at ok <;> cases ok <;> simp_all
  cases h : SemVer.valid value <;> simp_all

theorem valid_license {q : Question} {answer value : String} (license : q.key = "license")
    (ok : q.validate answer = .ok value) : value.isEmpty ∨ License.valid value := by
  unfold Question.validate at ok
  simp only [license] at ok
  generalize (if answer.isEmpty then q.fallback else answer) = entered at ok
  split at ok <;> cases ok <;> simp_all
  grind

end Vnpm.Package.Init.Prompt
