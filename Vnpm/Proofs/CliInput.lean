import Vnpm.Config.CliInput
import Vnpm.Config.Dependencies

namespace Vnpm.Config

theorem lastPath_position (key : String) (old value : Value) (before rest : Bindings)
    (absent : ∀ p ∈ before, p.1 ≠ key) :
    lastPath key value (before ++ (key,old) :: rest) =
      before ++ (key,value) :: rest.filter (·.1 != key) := by
  induction before with
  | nil => simp [lastPath]
  | cons p ps ih =>
    obtain ⟨k,v⟩ := p
    have miss : k ≠ key := absent _ (List.mem_cons_self ..)
    have tail := ih (fun p mem => absent p (List.mem_cons_of_mem _ mem))
    simp [lastPath,miss,tail]

theorem lastPath_keys (key : String) (value : Value) (writes : Bindings) :
    (lastPath key value writes).map Prod.fst =
      ((writes.map Prod.fst).takeWhile (· != key)) ++
      (if key ∈ writes.map Prod.fst then [key] else []) ++
      (((writes.map Prod.fst).dropWhile (· != key)).filter (· != key)) := by
  induction writes with
  | nil => simp [lastPath]
  | cons p ps ih =>
    obtain ⟨k,v⟩ := p
    by_cases same : k = key
    · subst k
      simp [lastPath,List.filter_map,Function.comp_def]
    · have miss := Ne.symm same
      by_cases old : key ∈ ps.map Prod.fst <;> simp [lastPath,same,miss,ih,old]

theorem lastPath_read (key : String) (value : Value) (writes : Bindings) :
    (lastPath key value writes).lookup key = (writes.lookup key).map (fun _ => value) := by
  induction writes with
  | nil => rfl
  | cons p ps ih =>
    obtain ⟨k,v⟩ := p
    by_cases same : k = key
    · subst k
      simp [lastPath,List.lookup]
    · have neq : (key == k) = false := by simp [Ne.symm same]
      simp [lastPath,same,neq,List.lookup,ih]

theorem assignPaths_current (base layer : Layer) (key : String)
    (fixed : base.unassigned key = false) :
    (assignPaths base layer key).1 = base := by
  unfold assignPaths
  split <;> simp [assignPath,fixed] <;>
    cases layer.bindings.lookup key <;> simp

theorem assignPaths_pair (base : Layer) (key : String) (first last : Value)
    (fresh : base.unassigned key = true) :
    let (defaults,own) := assignPaths base {bindings := [(key,last),(key,first)]} key
    defaults = {base.replace key first with fixedPaths := key :: base.fixedPaths} ∧
    own.bindings = [(key,last)] := by
  simp [assignPaths,assignPath,fresh,lastPath]

theorem ordered_simple (entries : Json.Fields)
    (normal : ∀ p ∈ entries, p.1 ∉ dynamicPaths) :
    orderedAssignments entries = (Json.object entries).fields := by
  have absent : entries.any (fun p => dynamicPaths.contains p.1) = false := by
    simpa [List.any_eq_false] using normal
  rw [orderedAssignments,absent]
  rfl

namespace CliInput

theorem text_scalar (ctx : Context) (key : String) (value : String)
    (single : (kinds.lookup key).any Kind.multiple = false)
    (string : literal (.text value) = .text value) :
    values ctx key [.text value] = ([(field ctx key (.text value))],false) := by
  simp [values,string,environmentItems,single]

theorem null_scalar (ctx : Context) (key : String) :
    values ctx key [.text "null"] = ([.null],(kinds.lookup key).any Kind.multiple) := by
  rfl

theorem boolean_scalar (ctx : Context) (key : String) (v : Bool) :
    values ctx key [.flag v] = ([.flag v],(kinds.lookup key).any Kind.multiple) := by
  rfl

theorem repeated_scalar (ctx : Context) (key : String) (a b : Value) (rest : List Value)
    (single : (kinds.lookup key).any Kind.multiple = false) :
    values ctx key (a :: b :: rest) =
      ([.sequence (((a :: b :: rest).map literal).reverse.map Value.slot)],false) := by
  simp [values,single]

theorem repeated_list (ctx : Context) (key : String) (a b : Value) (rest : List Value)
    (many : (kinds.lookup key).any Kind.multiple = true) :
    values ctx key (a :: b :: rest) =
      ([.sequence ((((a :: b :: rest).map literal).map (field ctx key)).reverse.map Value.slot)],false) := by
  simp [values,many]

theorem known_unchanged (ctx : Context) (raw : Bindings) (clean : Layer)
    (known : ∀ name ∈ clean.keys, (kinds.lookup name).isSome) :
    expand ctx raw clean = clean := by
  have all := List.all_eq_true.mpr known
  simp only [expand,all,ite_true]

theorem mixed_declarations (ctx : Context) (raw : Bindings) (clean : Layer)
    (name : String) (given : name ∈ clean.keys) (unknown : kinds.lookup name = none) :
    (expand ctx raw clean).declaredKeys = some clean.keys := by
  have miss : clean.keys.all (fun k => (kinds.lookup k).isSome) = false := by
    simp only [List.all_eq_false]
    exact ⟨name,given,by simp [unknown]⟩
  simp [expand,miss]

end CliInput

end Vnpm.Config
