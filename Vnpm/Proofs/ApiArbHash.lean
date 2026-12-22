import Vnpm.Api.ArbHash

namespace Vnpm.Api.ArbHash
open Graph.Extension

theorem includes_all (tag : String) (body : ByteArray) :
    (payload tag body).size = (header tag).size + body.size := by
  simp [payload]

theorem file_bytes (tag : String) (body : ByteArray) (i : Nat) (hi : i < body.size) :
    (payload tag body)[(header tag).size + i]'(by rw [includes_all]; omega) = body[i] := by
  unfold payload
  rw [ByteArray.getElem_append_right (by omega)]
  simp

theorem tag_bytes (tag : String) (body : ByteArray) (i : Nat) (hi : i < (header tag).size) :
    (payload tag body)[i]'(by rw [includes_all]; omega) = (header tag)[i] :=
  ByteArray.getElem_append_left hi

theorem same_tag (tag : String) (a b : ByteArray) :
    payload tag a = payload tag b ↔ a = b := ByteArray.append_right_inj _

theorem same_bytes (left right : String) (body : ByteArray) :
    payload left body = payload right body ↔ left = right := by
  unfold payload header
  rw [ByteArray.append_left_inj]
  have utf8 (x y : String) : x.toUTF8 = y.toUTF8 ↔ x = y := by
    cases x
    cases y
    simp [String.toUTF8]
  rw [utf8,String.append_left_inj,String.append_right_inj]

theorem module_formats (body : ByteArray) : payload "mjs" body ≠ payload "cjs" body :=
  fun h => (by decide : "mjs" ≠ "cjs") ((same_bytes _ _ body).mp h)

theorem protocol (j : Json) (body out : ByteArray) :
    input j body = .ok out ↔ ∃ format, j = .str format ∧ payload format body = out := by
  cases j <;> simp [input]

end Vnpm.Api.ArbHash
