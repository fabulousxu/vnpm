import Vnpm.Api.ConfigField

namespace Vnpm.Api.ConfigField

theorem list_first (t : Types) (s : String) (many : t.list = true) :
    encode t (select t s) = .arr [.str "list",.arr (((JS.trim s).splitOn "\n\n").map Json.str)] := by
  simp [select,many,encode]

theorem scalar_never_list (t : Types) (s : String) (xs : List String) :
    scalar t s ≠ .many xs := by
  unfold scalar
  split <;> try simp
  split <;> try simp
  split <;> simp

theorem blank_boolean (t : Types) (s : String) (empty : JS.trim s = "")
    (flag : t.boolean = true) (ordinary : t.list = false) (p : t.path = false)
    (text : t.string = false) :
    select t s = .literal (some true) := by
  simp [select,scalar,empty,flag,ordinary,p,text]

theorem preserves_strings (t : Types) (s : String) (plain : t.list = false)
    (string : t.path = true ∨ t.string = true) :
    select t s = .convert (JS.trim s) := by
  rcases string with h | h <;> simp [select,scalar,plain,h]

theorem number_nonempty (t : Types) (s : String) (plain : t.list = false)
    (numeric : t.numeric = true) (nonempty : JS.trim s ≠ "") :
    select t s = .convert (JS.trim s) := by
  simp [select,scalar,plain,numeric,nonempty]

theorem only_undefined (t : Types) (s : String) :
    scalar t s = .absent ↔
      s = "undefined" ∧ t.path = false ∧ t.string = false ∧ t.numeric = false := by
  by_cases h : s = "undefined"
  · subst s
    simp [scalar]
    grind
  · simp [scalar,h]
    split <;> try simp
    split <;> try simp
    split <;> simp_all

theorem date_priority (t : Types) (s : String) (day : t.date = true) :
    encode t (.convert s) = .arr [.str "date",ConfigText.syntaxOf s] := by
  simp [encode,day]

theorem mask_priority (t : Types) (s : String) (day : t.date = false) (mask : t.mask = true) :
    encode t (.convert s) = .arr [.str "mask",ConfigText.syntaxOf s,resolve t] := by
  simp [encode,day,conversion,mask]

theorem rows_reject (good : List Json) (bad : Json) (rest : List Json) (failure : row bad = .error invalid)
    (valid : ∃ vs, good.mapM row = .ok vs) :
    plan (.arr (good ++ bad :: rest)) = .error invalid := by
  obtain ⟨vs, h⟩ := valid
  simp [plan,List.mapM_append,h,List.mapM_cons,failure]
  rfl

end Vnpm.Api.ConfigField
