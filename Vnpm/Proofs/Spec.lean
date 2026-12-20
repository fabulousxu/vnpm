import Vnpm.Package.Spec

namespace Vnpm.Package.Spec

theorem alias_target {req : Request} {target out : Result} (h : alias req target = .ok out) :
    target.request.name.isSome ∧ ∃ c, target.source = .registry c ∧
      out.registryTarget? = some (target.request, c) := by
  unfold alias at h
  split at h
  · contradiction
  · split at h
    · contradiction
    · cases h
      simp_all [Result.registryTarget?]
      cases hn : target.request.name <;> simp_all
  · contradiction

theorem file_absolute (raw base home : String) :
    ∃ tail, (fromFile raw base home).fetch = "/" ++ tail := by
  simp only [fromFile, location]
  split <;> exact ⟨_, rfl⟩

def GitAttributes.exclusive (attrs : GitAttributes) : Prop :=
  ¬ (attrs.commit.any (!·.isEmpty) = true ∧ attrs.range.any (!·.isEmpty) = true)

theorem GitAttributes.add_exclusive {attrs out : GitAttributes} {part : String}
    (before : attrs.exclusive) (h : attrs.add part = .ok out) : out.exclusive := by
  unfold add at h
  simp only at h
  split at h
  · split at h
    · contradiction
    · split at h
      · contradiction
      · cases h
        simp_all [exclusive]
  · split at h
    · split at h
      · split at h
        · contradiction
        · split at h
          · contradiction
          · split at h
            · cases h
              simp_all [exclusive]
            · contradiction
      · split at h
        · contradiction
        · cases h
          exact before
      · cases h
        exact before
    · contradiction

private theorem fold_exclusive {parts : List String} {attrs out : GitAttributes}
    (before : attrs.exclusive) (h : parts.foldlM GitAttributes.add attrs = .ok out) :
    out.exclusive := by
  induction parts generalizing attrs with
  | nil => cases h; exact before
  | cons part parts ih =>
    cases step : attrs.add part with
    | error err => simp [List.foldlM_cons, step, bind, Except.bind] at h
    | ok next =>
      apply ih (GitAttributes.add_exclusive before step)
      simpa [List.foldlM_cons, step, bind, Except.bind] using h

theorem git_exclusive {fragment : String} {attrs : GitAttributes}
    (h : gitAttributes fragment = .ok attrs) : attrs.exclusive := by
  unfold gitAttributes at h
  split at h
  · cases h
    simp [GitAttributes.exclusive]
  · exact fold_exclusive (by simp [GitAttributes.exclusive]) h

end Vnpm.Package.Spec
