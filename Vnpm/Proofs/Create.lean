import Vnpm.Package.Init.Create

namespace Vnpm.Package.Init.Create

theorem plan_success {ctx : Spec.Context} {name : String} {rest : List String}
    {privacy : Option Bool} {out : Plan} (ok : plan ctx name rest privacy = .ok out) :
    translate ctx name = .ok out.packageName ∧ out.initPrivate = privacy ∧
      out.argv = out.packageName :: rest := by
  unfold plan at ok
  cases result : translate ctx name with
  | error err =>
    rw [result] at ok
    cases ok
  | ok init =>
    rw [result] at ok
    cases ok
    exact ⟨rfl, rfl, rfl⟩

theorem unscoped (name spec : String) (plain : Name.scope? name = none) :
    registryName name spec = "create-" ++ name ++ "@" ++ spec := by
  simp [registryName, plain]

end Vnpm.Package.Init.Create
