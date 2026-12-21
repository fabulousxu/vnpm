import Vnpm.Runtime.Archive

namespace Vnpm.Archive

theorem component_safe (p : Path) (s : String) (hs : s ∈ p.parts) :
    s.isEmpty = false ∧ s ≠ "." ∧ s ≠ ".." ∧ s.contains '/' = false ∧
      s.contains '\\' = false ∧ s.contains ':' = false ∧ s.contains '\x00' = false := by
  have h := p.valid
  simp [safePath] at h
  have hp := h.2 s hs
  simpa [safePart, and_assoc] using hp

theorem entry_no_parent (e : Entry) : ".." ∉ e.path.parts := by
  intro mem
  exact (component_safe e.path ".." mem).2.2.1 rfl

theorem root_stripped (name : String) (p : Path) (h : path name = .ok (some p)) :
    ∃ first rest, name.splitOn "/" = first :: rest ∧
      p.parts = rest.filter (fun s => !s.isEmpty && s != ".") := by
  unfold path at h
  split at h
  · rename_i first rest he
    refine ⟨first, rest, he, ?_⟩
    split at h
    · contradiction
    · dsimp only at h
      split at h
      · simp [pure, Except.pure] at h
      · split at h
        · simp [pure, Except.pure] at h
          subst p
          rfl
        · contradiction
  · simp [pure, Except.pure] at h

namespace Tar

theorem padded_bounds (size : Nat) :
    size ≤ padded size ∧ padded size < size + 512 ∧ padded size % 512 = 0 := by
  unfold padded block
  omega

theorem header_valid (head : ByteArray) (h : Header) (ok : header head = some h) :
    head.size = block ∧ number head 148 8 = some (checksum head) := by
  unfold header at ok
  by_cases check : (head.size == block && number head 148 8 == some (checksum head)) = true
  · simpa using check
  · simp [check, guard, failure] at ok

end Tar
end Vnpm.Archive

namespace Vnpm.Runtime.Archive

theorem raw_iff (bytes : ByteArray) (bound : Nat) :
    encoding bytes bound = .ok .raw ↔ bytes.size ≤ bound ∧
      ¬(bytes[0]? = some 31 ∧ bytes[1]? = some 139) := by
  unfold encoding
  split
  · rename_i h
    simp [Nat.not_le_of_gt h]
  · split <;> simp_all

theorem gzip_iff (bytes : ByteArray) (bound : Nat) :
    encoding bytes bound = .ok .gzip ↔ bytes.size ≤ bound ∧
      bytes[0]? = some 31 ∧ bytes[1]? = some 139 := by
  unfold encoding
  split
  · rename_i h
    simp [Nat.not_le_of_gt h]
  · split <;> simp_all

theorem limit_exact (bound : Nat) :
    (min bound limit).toUInt32.toNat = min bound limit := by
  rw [Nat.toUInt32, UInt32.toNat_ofNat', Nat.mod_eq_of_lt]
  have h := Nat.min_le_right bound limit
  unfold limit at h ⊢
  omega

theorem decoded_iff (bound : Nat) (status : UInt32) (data out : ByteArray) :
    decoded bound status data = .ok out ↔ status = 0 ∧ data.size ≤ bound ∧ data = out := by
  unfold decoded
  split
  · rename_i h
    rcases h with h | h
    · simp [h]
    · simp [Nat.not_le_of_gt h]
  · split <;> simp_all

theorem accepted_bounds (bound : Nat) (status : UInt32) (data out : ByteArray)
    (h : decoded (min bound limit) status data = .ok out) :
    out.size ≤ bound ∧ out.size ≤ limit := by
  obtain ⟨_, le, rfl⟩ := (decoded_iff _ _ _ _).mp h
  exact Nat.le_min.mp le

end Vnpm.Runtime.Archive
