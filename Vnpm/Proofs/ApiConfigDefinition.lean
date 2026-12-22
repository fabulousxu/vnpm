import Vnpm.Api.ConfigDefinition

namespace Vnpm.Api.ConfigDefinition

theorem violation_iff (own fields : List String) (key : Bool) :
    violation own fields key = none ↔
      (∀ k ∈ required, k ∈ own) ∧ key = true ∧ (∀ k ∈ fields, k ∈ allowed) := by
  unfold violation
  have req : required.find? (fun k => !own.contains k) = none ↔
      ∀ k ∈ required, k ∈ own := by simp [List.find?_eq_none]
  rw [← req]
  cases h : required.find? (fun k => !own.contains k) <;> cases key <;>
    simp [List.find?_eq_none]

theorem missing_first (fields : List String) (valid : Bool) (own : List String) (h : "type" ∉ own) :
    violation own fields valid = some "config lacks type" := by
  simp [violation,required,h]

theorem validate_iff (own fields : List String) (key : String) (valid : Bool) :
    validate (.arr [.str key,.bool valid,.arr (own.map Json.str),.arr (fields.map Json.str)]) =
      .ok .null ↔
    (∀ k ∈ required, k ∈ own) ∧ valid = true ∧ (∀ k ∈ fields, k ∈ allowed) := by
  have conv (xs : List String) : (xs.map Json.str).mapM Json.string? = some xs := by
    induction xs with
    | nil => rfl
    | cons a xs ih => simp [List.mapM_cons,Json.string?,ih]
  rw [← violation_iff]
  simp only [validate,conv]
  cases violation own fields valid <;> constructor <;> intro h <;> first | rfl | contradiction

theorem boolean_flag (key hint : String) (short : Option String) (off : Bool) :
    single key hint short .boolean off =
      shortPrefix short ++ (if off then "--" else "--no-") ++ key := by
  cases off <;> simp [single,String.append_assoc]

theorem number_hint (key : String) (number : Bool) (value : String) :
    hintFor key number (some value) = value := by rfl

theorem ignored_iff (kind : Atom) :
    argument kind = false ↔ kind = .absent ∨ kind = .repeatable ∨ kind = .boolean := by
  cases kind <;> simp [argument]

theorem flags_only (key hint : String) (short : Option String) (atoms : List Atom)
    (flags : ∀ a ∈ atoms, a = .absent ∨ a = .repeatable ∨ a = .boolean) :
    multiple key hint short atoms = shortPrefix short ++ "--" ++ key := by
  have empty : atoms.filter argument = [] := by
    apply List.filter_eq_nil_iff.mpr
    intro a ha
    rw [(ignored_iff a).mpr (flags a ha)]
    simp
  simp [multiple,empty]

theorem repeated_literals (key hint a b : String) (short : Option String)
    (x : a ≠ "") (y : b ≠ "") :
    multiple key hint short [.boolean,.literal a,.absent,.literal b,.repeatable] =
      let text := "--no-" ++ key ++ "|" ++ shortPrefix short ++ "--" ++ key ++ " " ++ "<" ++ a ++ "|" ++ b ++ ">"
      text ++ " [" ++ text ++ " ...]" := by
  have joined : String.intercalate "|" ([a,b].filter (· != "")) = a ++ "|" ++ b := by
    simp [x,y]
  have vals : ([Atom.boolean,.literal a,.absent,.literal b,.repeatable].filter argument).mapM literal? =
      some [a,b] := by rfl
  simp only [multiple,vals,joined]
  simp [argument,repeatUsage,String.append_assoc]
  rw [show " <" = " " ++ "<" by rfl]
  simp only [String.append_assoc]

theorem plural_description (a b : String) :
    description [.named a,.repeatable,.named b] = a ++ " or " ++ b ++ " (can be set multiple times)" := by
  rfl

end Vnpm.Api.ConfigDefinition
