import Vnpm.Runtime.Api

namespace Vnpm.Api

theorem parsed_request (raw : ByteArray) (name : String) (args : Json)
    (ok : decode raw = .ok (name,args)) :
    raw.size ≤ limit ∧ ∃ s frame, String.fromUTF8? raw = some s ∧
      Json.parse s = .ok frame ∧ unpack frame = .ok (name,args) := by
  simp only [decode] at ok
  split at ok
  · contradiction
  next h =>
    split at ok
    next s eq1 =>
      split at ok
      next frame eq2 =>
        exact ⟨Nat.le_of_not_lt h, s, frame, eq1, eq2, ok⟩
      · contradiction
    · contradiction

theorem oversized (raw : ByteArray) (large : limit < raw.size) :
    decode raw = .error tooLarge := by
  simp only [decode,large,ite_eq_left]
  rfl

theorem unique_frame (frame : Json) (name : String) (args : Json)
    (ok : unpack frame = .ok (name,args)) :
    frame = .arr [.str "vnpm/1", .str name, args] := by
  unfold unpack at ok
  split at ok <;> simp_all

theorem failures_distinct (error : Error) (value : Json) :
    answer (.error error) ≠ answer (.ok value) := by
  simp [answer]

namespace Funding

theorem keeps_length (i : Input) (many : i.many = true) :
    (normalize i).items.length = i.slots.length := by simp [normalize,many,Json.items]

theorem wrap_iff (s : Slot) : action s = .str "wrap" ↔ s.shape = .shorthand := by
  cases h : s.shape <;> simp [action,h]

theorem reuse_iff (s : Slot) : action s = .str "reuse" ↔ s.shape = .nested ∨ s.shape = .other := by
  cases h : s.shape <;> simp [action,h]

theorem falsy_scalar (i : Input) (scalar : i.many = false) (empty : i.truthy = false) :
    normalize i = .null ∧ valid i = false := by simp [normalize,valid,scalar,empty]

theorem permit_url (s : Slot) :
    permitted s = true ↔ (s.protocol = "http:" ∨ s.protocol = "https:") ∧ s.hasHost = true := by
  simp [permitted]

theorem valid_array (i : Input) (many : i.many = true) :
    valid i = true ↔ i.truthy = true ∧ ∀ s ∈ i.slots, item s = true := by
  simp [valid,many,List.all_eq_true]

theorem excludes_nested (i : Input) (many : i.many = true) (h : valid i = true)
    (s : Slot) (mem : s ∈ i.slots) : s.shape ≠ .nested := by
  have accept := ((valid_array i many).mp h).2 s mem
  intro array
  simp [item,array] at accept

theorem allowed_scalar (i : Input) (scalar : i.many = false) (h : valid i = true) :
    i.truthy = true ∧ ∃ s, i.slots.head? = some s ∧
      (s.protocol = "http:" ∨ s.protocol = "https:") ∧ s.hasHost = true := by
  simpa [valid,scalar,Option.any_eq_true,permit_url] using h

end Funding
end Vnpm.Api
