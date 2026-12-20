import Vnpm.Graph.Validity

namespace Vnpm.Graph

theorem Dependency.valid_iff (d : Dependency) (o : Origin) (c : Candidate) :
    (d.validate o c).valid = true ↔ c.name = d.name ∧
      ((Validity.check o c d.spec).valid = true ∨
        ∃ alt, d.accept = some alt ∧ (Validity.check o c alt).valid = true) := by
  by_cases h : c.name = d.name
  · cases ha : d.accept <;> cases hv : (Validity.check o c d.spec).valid <;>
      simp [Dependency.validate, Validity.accepted, h, ha, hv]
  · simp [Dependency.validate, h]

theorem Validity.errors_retained (o : Origin) (c : Candidate) (text : String)
    (alt : Option String) (e : String × Package.Spec.Error) (he : e ∈ (check o c text).errors) :
    e ∈ (accepted o c text alt).errors := by
  unfold accepted
  dsimp
  split
  · exact he
  · cases alt <;> simp [he]

theorem Validity.workspace_link (install : Bool) (c : Candidate) (path : String)
    (h : c.workspace = true) :
    directory install c path = true ↔ c.isLink = true ∧ Config.Path.absolute "/" c.realpath = path := by
  simp [directory, h]

theorem Validity.tarball_not_link (c : Candidate) (p : Package.Spec.Local)
    (h : tarball c p = true) : c.isLink = false := by
  simp only [tarball, Bool.and_eq_true, Bool.not_eq_true'] at h
  exact h.1

theorem Dependency.missing_iff (d : Dependency) (top localChild : Bool)
    (v : Option Validation) :
    d.problem top localChild v = some .missing ↔ v = none ∧ d.kind.isOptional = false := by
  cases v with
  | none => cases h : d.kind.isOptional <;> simp [Dependency.problem, h]
  | some val => simp [Dependency.problem]; split <;> simp_all

theorem Dependency.present_valid_iff (d : Dependency) (top localChild : Bool) (v : Validation) :
    d.problem top localChild (some v) = none ↔
      (d.kind.isPeer = true → localChild = true → top = true) ∧ v.valid = true := by
  cases hp : d.kind.isPeer <;> cases top <;> cases localChild <;> cases hv : v.valid <;>
    simp [Dependency.problem, hp, hv]

end Vnpm.Graph
