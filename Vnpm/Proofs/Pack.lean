import Vnpm.Archive.Pack
import Vnpm.Proofs.Writer

namespace Vnpm.Archive.Pack

theorem portable_rights (mode : Nat) (exec : Bool) :
    let m := portable mode exec
    m.testBit 8 = true ∧ m.testBit 7 = true ∧ m.testBit 4 = false ∧ m.testBit 1 = false := by
  simp +decide [portable, Nat.testBit_and, Nat.testBit_or]

theorem executable (mode : Nat) :
    let m := portable mode true
    m.testBit 6 = true ∧ m.testBit 3 = true ∧ m.testBit 0 = true := by
  simp +decide [portable, Nat.testBit_and, Nat.testBit_or]

theorem member_valid (pkg : Json) (name : String) (mode : Nat) (bytes : ByteArray)
    (e : Entry) (created : member pkg name mode bytes = .ok e) :
    safePath (name.splitOn "/") = true ∧ e.path.parts = name.splitOn "/" ∧
      e.bytes = bytes ∧ e.mode = portable mode (isBin pkg name) := by
  by_cases safe : safePath (name.splitOn "/") = true
  · simp [member, safe, pure, Except.pure] at created
    subst e
    exact ⟨safe, rfl, rfl, rfl⟩
  · simp [member, safe, throw, throwThe, MonadExceptOf.throw] at created

theorem stripped_field (doc : Package.Document) (key : String) (v : Json)
    (mem : (key, v) ∈ (doc.content.erase "patchedDependencies").fields) :
    (key, v) ∈ doc.content.fields ∧ key ≠ "patchedDependencies" := by
  simpa [Json.erase, Json.fields] using mem

end Vnpm.Archive.Pack
