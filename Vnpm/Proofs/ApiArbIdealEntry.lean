import Vnpm.Api.ArbIdealEntry
import Vnpm.Api.ArbIdealSettings
import Vnpm.Api.ArbIdealBuild

namespace Vnpm.Api.ArbIdealEntry

theorem bypass (cached : Bool) : schedule cached = .null ↔ cached = true := by
  cases cached <;> simp [schedule,steps]

theorem same_scope : (schedule false).get "tracker" = ArbIdealSettings.rules.get "timer" ∧
    (schedule false).get "tracker" = ArbIdealBuild.rules.get "tracker" := ⟨rfl,rfl⟩

theorem as_sent : (schedule false).get "commands" =
    .arr (((steps false).map Step.name).map Json.str) := rfl

theorem once (cached : Bool) : ((steps cached).map Step.name).Nodup := by
  cases cached <;> decide

theorem complete (step : Step) (cached : Bool) :
    step.name ∈ (steps cached).map Step.name ↔ cached = false := by
  cases cached <;> cases step <;> decide

/-- Dependencies on the *results* of previous commands. In particular
    optional failures can only be distinguished after flag propagation. -/
def needs : Step → List Step
  | .init => []
  | .extensions => [.init]
  | .inflate => [.init,.extensions]
  | .requests => [.init,.inflate]
  | .build => [.extensions,.inflate,.requests]
  | .flags => [.build]
  | .failures => [.build,.flags]
  | .finish => [.init,.requests,.flags,.failures]

theorem prior (step required : Step) (h : required ∈ needs step) :
    required.name ∈ ((steps false).map Step.name).takeWhile (· != step.name) := by
  cases step <;> cases required <;> revert h <;> decide

private theorem mem_before {key value : String} (done remaining : List String)
    (member : value ∈ (done ++ key :: remaining).takeWhile (· != key)) : value ∈ done := by
  induction done with
  | nil => simp at member
  | cons x xs ih =>
    by_cases same : x = key
    · simp [same] at member
    · simp [same] at member
      exact List.mem_cons.mpr (member.imp_right ih)

theorem dependencies_done (cached : Bool) (step required : Step)
    (done remaining : List String)
    (position : (steps cached).map Step.name = done ++ step.name :: remaining)
    (h : required ∈ needs step) : required.name ∈ done := by
  have sent := (complete step cached).mp (by simp [position])
  subst cached
  exact mem_before done remaining (position ▸ prior step required h)

theorem finish_last (cached : Bool) (done remaining : List String)
    (position : (steps cached).map Step.name = done ++ Step.finish.name :: remaining) :
    remaining = [] := by
  have sent := (complete .finish cached).mp (by simp [position])
  subst cached
  have length := congrArg List.length position
  have deps : ["init","extensions","inflate","requests","build","flags","failures"] ⊆ done := by
    intro name member
    apply mem_before (key := Step.finish.name) done remaining
    rw [← position]
    exact member
  have lower := List.Nodup.length_le_of_subset (by decide) deps
  simp [steps] at length lower
  exact List.length_eq_zero_iff.mp (by omega)

end Vnpm.Api.ArbIdealEntry
