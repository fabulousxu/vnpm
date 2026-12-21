import Vnpm.Runtime.Retirement

namespace Vnpm.Runtime.Retirement

open Config Graph Install

theorem shallow_iff (c : Diff.Change) (n : Node) :
    shallow c = some n ↔ c.parent = "" ∧
      (c.edit = .remove n ∨ ∃ next, c.edit = .change n next) := by
  rcases c with ⟨e,p⟩
  cases e <;> simp [shallow, String.isEmpty_iff]

theorem slots_iff (t : Tree) (n : Node) (path : String) :
    path ∈ slots t n ↔ path = n.path ∨ ∃ file, (path,file) ∈ Command.binFiles t n := by
  simp [slots, List.mem_map, Prod.exists]

theorem tag_chars (digest : String) (c : Char) (h : c ∈ tag digest) :
    c.isAlphanum = true := by
  exact (List.mem_filter.mp (List.mem_of_mem_take h)).2

theorem tag_length (digest : String) : (tag digest).length ≤ 8 := by
  simp only [tag, List.length_take]
  exact Nat.min_le_left ..

theorem record_label (p : Plan) (root path digest : String) :
    (p.record root path digest).hints[Path.relative root path]? = some (leaf path digest) := by
  simp [Plan.record]

theorem reported_drop (tree : Tree) (subject : Node) (loc : String) (prior drop : Locations)
    (n : Node) (h : n ∈ dropped tree subject loc prior drop) :
    n = subject ∧ drop.contains loc = true ∧ prior.contains loc = false ∨
      n ∈ tree.all ∧ drop.contains n.location = true ∧ prior.contains n.location = false := by
  unfold dropped at h
  split at h
  · rename_i fresh
    rcases List.mem_cons.mp h with eq | rest
    · left
      exact ⟨eq, by simpa using fresh⟩
    · right
      simp only [List.mem_filter, Bool.and_eq_true, Bool.not_eq_true'] at rest
      exact ⟨rest.1,rest.2.1.2,rest.2.2⟩
  · right
    simp only [List.mem_filter, Bool.and_eq_true, Bool.not_eq_true'] at h
    exact ⟨h.1,h.2.1.2,h.2.2⟩

end Vnpm.Runtime.Retirement

namespace Vnpm.Runtime.Transaction

theorem backup_private (nonce : String) (label : Option String) :
    backupName nonce label = nonce ∨
      ∃ hint, label = some hint ∧ backupName nonce label = nonce ++ "-" ++ hint ∧
        hint.contains '/' = false ∧ hint.contains '\x00' = false ∧
        nonce.utf8ByteSize + 1 + hint.utf8ByteSize ≤ 255 := by
  cases label with
  | none => exact .inl rfl
  | some hint =>
    simp only [backupName]
    split
    · exact .inl rfl
    · rename_i ok
      right
      exact ⟨hint, rfl, rfl, by simpa [or_assoc] using ok⟩

theorem backup_no_traversal (nonce hint : String) (h : hint.contains '/' = true) :
    backupName nonce (some hint) = nonce := by
  simp [backupName, h]

end Vnpm.Runtime.Transaction
