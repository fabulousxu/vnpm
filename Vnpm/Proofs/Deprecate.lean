import Vnpm.Registry.Deprecate
import Vnpm.Proofs.Json

namespace Vnpm.Registry.Deprecate

theorem untouched (s : Selection) (ver : String) (v : Json)
    (skip : matchesVersion s ver = false) : edit s (ver,v) = .ok (ver,v) := by
  simp [edit,skip]

theorem selected (s : Selection) (ver : String) (fields : Json.Fields)
    (hit : matchesVersion s ver = true) :
    edit s (ver,.obj fields) =
      .ok (ver,.obj (Json.put "deprecated" (.str s.message) fields)) := by
  simp [edit,hit,mark,Except.map]

theorem marked (s : Selection) (ver : String) (fields : Json.Fields) (out : Json)
    (hit : matchesVersion s ver = true) (ok : edit s (ver,.obj fields) = .ok (ver,out)) :
    out.get? "deprecated" = some (.str s.message) ∧
      ∀ k, k ≠ "deprecated" → out.get? k = fields.lookup k := by
  rw [selected s ver fields hit] at ok
  cases ok
  exact ⟨Json.lookup_put ..,fun _ h => Json.lookup_put_other h ..⟩

theorem bad_version (s : Selection) (ver : String) (hit : matchesVersion s ver = true) :
    (edit s (ver,.null)).isOk = false := by
  simp [edit,hit,mark,Except.map,Except.isOk,Except.toBool]

theorem edit_key {s : Selection} {x y : String × Json} (ok : edit s x = .ok y) :
    y.1 = x.1 := by
  unfold edit at ok
  split at ok
  · cases hm : mark s.message x.2 <;> simp [hm,Except.map] at ok
    subst y
    rfl
  · cases ok
    rfl

theorem edited {s : Selection} {xs ys : Json.Fields} (ok : xs.mapM (edit s) = .ok ys) :
    ys.map Prod.fst = xs.map Prod.fst ∧
    processed s xs = (xs.map Prod.fst).filter (matchesVersion s) ∧
    ∀ (i : Nat) x, xs[i]? = some x → ∃ y, ys[i]? = some y ∧ edit s x = .ok y := by
  induction xs generalizing ys with
  | nil =>
    change Except.ok [] = _ at ok
    cases ok
    simp [processed]
  | cons e rest ih =>
    rw [List.mapM_cons] at ok
    cases he : edit s e with
    | error _ => rw [he] at ok; contradiction
    | ok y =>
      rw [he] at ok
      cases hr : rest.mapM (edit s) with
      | error _ => rw [hr] at ok; contradiction
      | ok tail =>
        rw [hr] at ok
        cases ok
        obtain ⟨keys,done,all⟩ := ih hr
        refine ⟨by simp [edit_key he,keys],?_,?_⟩
        · unfold processed at done ⊢
          have success : (Except.ok y : Except String (String × Json)).isOk = true := rfl
          simp [List.takeWhile,he,success,List.filter_cons,done]
        · intro i x h
          cases i with
          | zero =>
            simp at h
            subst x
            exact ⟨y,rfl,he⟩
          | succ i =>
            simpa using all i x (by simpa using h)

theorem changes {s : Selection} {pkg out : Json} {fields : Json.Fields}
    (ok : update s pkg fields = .ok out) :
    ∃ ys, fields.mapM (edit s) = .ok ys ∧ out.get? "versions" = some (.obj ys) ∧
      ∀ k, k ≠ "versions" → out.get? k = pkg.get? k := by
  unfold update at ok
  cases hm : fields.mapM (edit s) with
  | error _ => rw [hm] at ok; contradiction
  | ok ys =>
    rw [hm] at ok
    cases ok
    exact ⟨ys,rfl,Json.lookup_put ..,fun _ h => Json.lookup_put_other h ..⟩

theorem preview (names : List String) (pkg : Json) : request true names pkg = none := by
  simp [request]

theorem empty (dry : Bool) (pkg : Json) : request dry [] pkg = none := by
  simp [request]

theorem permitted {dry : Bool} {versions : List String} {body : Json} {c : Submit.Change}
    (ok : request dry versions body = some c) :
    dry = false ∧ versions ≠ [] ∧ c.method = .put ∧ c.data = some body.render.toUTF8 := by
  unfold request at ok
  split at ok
  · contradiction
  · rename_i permitted
    cases ok
    simp_all [Submit.json]

end Vnpm.Registry.Deprecate
