import Vnpm.Api.ArbSpec

namespace Vnpm.Api.ArbSpec

open Package

theorem omitted (key : String) (value : Option String) :
    prop key value = [] ↔ value = none := by
  cases value <;> simp [prop]

theorem absent_nullable (value : Option String) :
    nullable value = .null ↔ value = none := by
  cases value <;> simp [nullable]

theorem described_type (origin : String) (s : Spec.Result) :
    ((describe origin s).items.headD .null).get? "type" = some (.str s.type) := by
  simp [describe,base,Json.items,Json.get?,Json.fields]

theorem escaped_name (request : Spec.Request) (name : String) (h : request.name = some name) :
    ("escapedName",Json.str (name.replace "/" "%2f")) ∈ identifier request := by
  simp [identifier,Spec.Request.escapedName?,prop,h]

theorem alias_target (origin : String) (r : Spec.Request) (c : Spec.Constraint) :
    ((Json.obj (extra origin (.alias r c))).get "subSpec").get "registry" = .bool true := by
  cases r with
  | mk raw name spec =>
    cases name <;> simp [extra,base,Json.get,Json.get?,Json.fields,Spec.Result.registry,
      identifier,prop,Spec.Request.escapedName?,Spec.Request.scope?]
    all_goals try split
    all_goals simp [List.lookup]

theorem hosted_git (s : Spec.Source) (h : hosted s = true) :
    ∃ g repo, s = .git g ∧ g.hosted = some repo := by
  cases s <;> simp_all [hosted, Option.isSome_iff_exists]

theorem report_ok (origin raw : String) (r : Except Spec.Error Spec.Result) (data : Json) :
    report origin raw r = .ok data ↔ ∃ spec, r = .ok spec ∧ describe origin spec = data := by
  cases r <;> simp [report,Except.map,Except.mapError]

theorem invalid_name (ctx : Spec.Context) (name spec raw : String) (error : Spec.Error)
    (invalidName : Spec.request (some name) spec (some raw) = .error error) :
    resolve ctx (some name) spec raw = .error error := by
  unfold resolve
  rw [invalidName]
  rfl

theorem resolve_origin (cwd home origin name spec raw : String) (data : Json)
    (h : plan (.arr [.str "resolve",.str cwd,.str home,.str origin,.str name,.str spec,.str raw]) =
      .ok data) :
    ∃ result, resolve ⟨Config.Path.absolute cwd origin,home⟩ (some name) spec raw = .ok result ∧
      describe origin result = data := by
  exact (report_ok _ _ _ _).mp h

end Vnpm.Api.ArbSpec
