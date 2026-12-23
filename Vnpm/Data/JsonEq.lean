import Vnpm.Data.Json

namespace Vnpm.Json

/- Structural equality for configuration values containing JSON. The
    comparison includes object key order and the exact decimal scale. -/
mutual
def decideEq (a b : Json) : Decidable (a = b) := by
  cases a <;> cases b <;> try (apply isFalse; intro h; cases h; done)
  · exact .isTrue rfl
  · simp only [Json.bool.injEq]; infer_instance
  · simp only [Json.num.injEq]; infer_instance
  · simp only [Json.str.injEq]; infer_instance
  · simp only [Json.arr.injEq]; exact decideItems _ _
  · simp only [Json.obj.injEq]; exact decideFields _ _

def decideItems (a b : List Json) : Decidable (a = b) := by
  cases a <;> cases b <;> try (apply isFalse; intro h; cases h; done)
  · exact .isTrue rfl
  · rename_i x xs y ys
    simp only [List.cons.injEq]
    letI := decideEq x y
    letI := decideItems xs ys
    infer_instance

def decideFields (a b : Fields) : Decidable (a = b) := by
  cases a <;> cases b <;> try (apply isFalse; intro h; cases h; done)
  · exact .isTrue rfl
  · rename_i x xs y ys
    simp only [List.cons.injEq, Prod.ext_iff]
    letI := decideEq x.2 y.2
    letI := decideFields xs ys
    infer_instance
end

end Vnpm.Json
