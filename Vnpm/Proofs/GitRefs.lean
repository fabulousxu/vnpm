import Vnpm.Proofs.GitRemote
import Vnpm.Proofs.GitSource

namespace Vnpm.Package.GitSource

theorem register_name (raw acc : RefIndex) (r : Ref) (plain : r.name.endsWith "^{}" = false) :
    (register raw acc r)[r.name]? = some (raw[r.name ++ "^{}"]?.getD r.sha) := by
  simp [register,plain]

theorem register_short (raw acc : RefIndex) (r : Ref) (plain : r.name.endsWith "^{}" = false) :
    (register raw acc r)[shortName r.name]? = some (raw[r.name ++ "^{}"]?.getD r.sha) := by
  simp only [register,plain,Bool.false_eq_true,↓reduceIte]
  rw [Std.HashMap.getElem?_insert,Std.HashMap.getElem?_insert_self]
  simp

theorem register_other (raw acc : RefIndex) (r : Ref) (key : String)
    (long : key ≠ r.name) (short : key ≠ shortName r.name) :
    (register raw acc r)[key]? = acc[key]? := by
  unfold register
  split <;> simp [Std.HashMap.getElem?_insert,Ne.symm long,Ne.symm short]

theorem register_peeled (raw acc : RefIndex) (r : Ref) (peeled : r.name.endsWith "^{}" = true) :
    register raw acc r = acc := by simp [register,peeled]

theorem stable_name (raw acc : RefIndex) (rest : List Ref) (key : String)
    (unaffected : ∀ r ∈ rest, key ≠ r.name ∧ key ≠ shortName r.name) :
    (rest.foldl (register raw) acc)[key]? = acc[key]? := by
  induction rest generalizing acc with
  | nil => rfl
  | cons r tail ih =>
    have h := unaffected r (by simp)
    rw [List.foldl_cons,ih _ (fun x hx => unaffected x (by simp [hx])),register_other _ _ _ _ h.1 h.2]

/-- A short name denotes its last assignment, including any subsequent
    peel record. A raw head with the same short name still has its own key. -/
theorem last_short (before after : List Ref) (r : Ref) (plain : r.name.endsWith "^{}" = false)
    (last : ∀ t ∈ after, shortName r.name ≠ t.name ∧ shortName r.name ≠ shortName t.name) :
    let entries := before ++ r :: after
    let raw := Std.HashMap.ofList (entries.map fun row => (row.name,row.sha))
    (indexRefs entries)[shortName r.name]? = some (raw[r.name ++ "^{}"]?.getD r.sha) := by
  simp only [indexRefs,List.foldl_append,List.foldl_cons]
  rw [stable_name _ _ _ _ last, register_short _ _ _ plain]

end Vnpm.Package.GitSource

namespace Vnpm.Package.GitRemote

open GitSource

theorem pin_advertised (refs : List Ref) (name sha : String)
    (named : validId name = false) (bound : (indexRefs refs)[name]? = some sha) :
    pin refs name = sha := by simp [pin,named,announced,bound]

theorem pin_expression (refs : List Ref) (name : String)
    (unbound : (indexRefs refs)[name]? = none) :
    pin refs name = name := by simp [pin,announced,unbound]

/-- Once a commit name was resolved, a later lookup cannot substitute
    another commit even when the short name has moved. -/
theorem pin_checked (refs : List Ref) (name sha : String) (id : GitSource.Id)
    (named : validId name = false) (bound : (indexRefs refs)[name]? = some sha)
    (valid : validId sha) (ok : verify (pin refs name) id) : id.text = sha := by
  rw [pin_advertised refs name sha named bound] at ok
  exact pinned sha id valid ok

end Vnpm.Package.GitRemote
