import Vnpm.Resolver.Inflate
import Vnpm.Proofs.Legacy
import Vnpm.Proofs.Object

namespace Vnpm.Lockfile.Legacy

open Package

theorem pin_exact {ctx : Spec.Context} {slot : String} {lock info : Json}
    {req : Spec.Request} {v : SemVer.Version} (h : pin? ctx slot lock info = some (req,v)) :
    Update.truthy (info.get "link") = false ∧
    (info.text "resolved" = "" ∨ (info.text "resolved").startsWith "https://" = true ∨
      (info.text "resolved").startsWith "http://" = true) ∧
    ∃ spec, Spec.resolve ctx slot (lock.text "version") = .ok spec ∧
      spec.registryTarget? = some (req,.version v) := by
  unfold pin? at h
  simp only [guard,Bool.and_eq_true,Bool.not_eq_true',Bool.or_eq_true,String.isEmpty_iff] at h
  split at h
  · rename_i allowed
    cases p : Spec.resolve ctx slot (lock.text "version") with
    | error e => simp [p,Except.toOption] at h
    | ok spec =>
      simp only [p,Except.toOption,Option.bind_eq_bind,Option.bind_some] at h
      refine ⟨allowed.1, or_assoc.mp allowed.2, spec, rfl, ?_⟩
      cases u : spec.registryTarget? with
      | none => simp [u] at h
      | some pair =>
        obtain ⟨r,k⟩ := pair
        cases k <;> simp_all
  · contradiction

theorem forInstall_preserves {ctx : Spec.Context} {name : Option String} {lock info : Json} {key : String}
    (other : key ≠ "name") (version : key ≠ "version") :
    (forInstall ctx name lock info).get? key = info.get? key := by
  unfold forInstall
  split <;> try rfl
  split <;> try rfl
  split <;> simp [Json.get_set_other other,Json.get_set_other version]

theorem forInstall_identity {ctx : Spec.Context} {slot pkg : String} {lock info : Json}
    {target : Spec.Request} {v : SemVer.Version}
    (pin : pin? ctx slot lock info = some (target,v)) (name : target.name = some pkg) :
    let row := forInstall ctx (some slot) lock info
    row.text "name" = pkg ∧ row.text "version" = v.full ∧
      row.get? "resolved" = info.get? "resolved" ∧ row.get? "integrity" = info.get? "integrity" := by
  simp [forInstall,pin,name,Json.text,Json.get,Json.get_set,Json.string?,
    Json.get_set_other (by decide : "name" ≠ "version"),
    Json.get_set_other (by decide : "resolved" ≠ "version"),Json.get_set_other (by decide : "resolved" ≠ "name"),
    Json.get_set_other (by decide : "integrity" ≠ "version"),Json.get_set_other (by decide : "integrity" ≠ "name")]

theorem modern (ctx : Spec.Context) (pkg : Json) (state : State) (read : state.needsLegacy = false) :
    convert ctx pkg state true = .ok state := by
  simp only [convert,read,Bool.not_false,↓reduceIte]
  rfl

end Vnpm.Lockfile.Legacy

namespace Vnpm.Resolver.Inflate

open Graph

theorem registry_name (n : Node) (plain : n.isLink = false) (named : n.packageName ≠ "")
    (registry : n.resolved = "" ∨ n.resolved.startsWith "https://" = true ∨
      n.resolved.startsWith "http://" = true) : requestName n = n.packageName := by
  unfold requestName
  rw [ite_eq_left]
  simp only [Bool.and_eq_true,Bool.or_eq_true,Bool.not_eq_true',plain,
    String.isEmpty_iff,or_assoc,registry]
  simp [named]

theorem validate_ok {n : Node} {req : Package.Spec.Request} {pkg : Json}
    (ok : validate n req pkg = .ok ()) :
    req.name = some (pkg.text "name") ∧
      (n.integrity ≠ "" → (Integrity.parse n.integrity).isEmpty = false ∧
        Integrity.compatible (Integrity.parse n.integrity) (Integrity.parse (pkg.text "_integrity")) = .ok ()) := by
  unfold validate at ok
  split at ok
  · contradiction
  rename_i name
  refine ⟨by simpa using name,fun nonempty => ?_⟩
  simp [nonempty] at ok
  split at ok
  · contradiction
  rename_i hashes
  refine ⟨by simpa using hashes,?_⟩
  cases eq : Integrity.compatible (Integrity.parse n.integrity) (Integrity.parse (pkg.text "_integrity")) with
  | ok u => rfl
  | error e => simp [eq,Except.mapError] at ok

theorem conflict_preserves_lock (n : Node) (spec : Package.Spec.Result)
    (req : Package.Spec.Request) (k : Package.Spec.Constraint) (pkg : Json)
    (registry : spec.registryTarget? = some (req,k))
    (recorded : n.integrity ≠ "")
    (conflict : Integrity.compatible (Integrity.parse n.integrity)
      (Integrity.parse (pkg.text "_integrity")) ≠ .ok ()) :
    (recover n spec (.ok pkg)).1 = n ∧ (recover n spec (.ok pkg)).2.isSome = true := by
  cases result : validate n req pkg with
  | ok u => exact absurd ((validate_ok result).2 recorded).2 conflict
  | error e => simp [recover,Except.bind,supplement,registry,result]

theorem accepted_fields {n next : Node} {spec : Package.Spec.Result} {pkg : Json}
    (ok : supplement n spec pkg = .ok next) :
    next.integrity = n.integrity ∧ next.resolved = n.resolved ∧ next.name = n.name ∧
    next.location = n.location ∧ next.packageName = pkg.text "name" ∧
    next.pkg.get? "dependencies" = pkg.get? "dependencies" := by
  unfold supplement at ok
  dsimp only at ok
  split at ok <;> try contradiction
  all_goals
    cases ok
    simp [Node.packageName,Json.text,Json.get,Json.get_set_other (by decide : "name" ≠ "_id"),
      Json.get_set_other (by decide : "dependencies" ≠ "_id")]

end Vnpm.Resolver.Inflate
