import Vnpm.Proofs.GitAttributes
import Vnpm.Proofs.GitLegacyEncoding

namespace Vnpm.Archive.GitIdent

open GitModules

theorem short_keyword (buf : Bool) :
    advance buf .plain 36 = .more .dollar ∧
    advance buf .dollar 73 = .more .first ∧
    advance buf .first 100 = .more .name ∧
    advance buf .name 36 = .replace 4 := by
  cases buf <;> decide

theorem no_line_crossing (buf : Bool) (s : Cursor) :
    advance buf s 10 = .more .plain := by
  cases buf <;> cases s <;> rfl

theorem replace_iff (buf : Bool) (s : Cursor) (b : UInt8) (n : Nat) :
    advance buf s b = .replace n ↔
      b = 36 ∧ ((s = .name ∧ n = 4) ∨
        ∃ k padded prev, s = .payload k padded prev false ∧ n = k + 5) := by
  cases s <;> simp [advance]
  · split <;> simp_all [eq_comm]
  · rename_i k padded prev other
    by_cases stop : b = 36
    · subst b
      cases other <;> simp <;> grind
    · by_cases newline : b = 10
      · subst b; simp
      · simp [stop,newline]
        split <;> simp

theorem push_pos (raw repl : ByteArray) (buf : Bool) (limit : Nat) (s t : State) (b : UInt8)
    (ok : push buf raw repl limit s b = some t) : t.pos = s.pos + 1 := by
  cases step : advance buf s.cursor b with
  | more cursor =>
    simp [push,step] at ok
    subst t
    rfl
  | replace n =>
    simp only [push,step] at ok
    split at ok
    · contradiction
    · simp at ok
      subst t
      rfl

theorem replaced (raw repl : ByteArray) (buf : Bool) (limit : Nat) (s t : State) (b : UInt8) (n : Nat)
    (found : advance buf s.cursor b = .replace n)
    (ok : push buf raw repl limit s b = some t) :
    s.copied ≤ s.pos + 1 - n ∧ t.copied = s.pos + 1 ∧
    t.out = s.out ++ raw.extract s.copied (s.pos + 1 - n) ++ repl ∧ t.out.size ≤ limit := by
  simp only [push,found] at ok
  split at ok
  · contradiction
  · rename_i fits
    simp at fits ok
    subst t
    simp [ByteArray.size_extract]
    omega

theorem finish_bound (raw out : ByteArray) (n : Nat) (s : State)
    (h : finish raw n s = some out) :
    s.pos = raw.size ∧ out.size ≤ n ∧ out = s.out ++ raw.extract s.copied raw.size := by
  by_cases ok : (s.pos = raw.size ∧ s.copied ≤ raw.size) ∧ s.out.size + (raw.size - s.copied) ≤ n
  · simp [finish,guard,ok] at h
    subst out
    simp [ok.1.1,ByteArray.size_extract,ok.2]
  · simp [finish,guard,ok] at h
    contradiction

theorem expand_bound (buf : Bool) (oid : Package.GitSource.Id) (raw out : ByteArray) (n : Nat)
    (ok : expand buf oid raw n = some out) : out.size ≤ n := by
  obtain ⟨s,_,finished⟩ := Option.bind_eq_some_iff.mp ok
  exact (finish_bound raw out n s finished).2.1

theorem convert_accounted (enabled buf : Bool) (oid : Package.GitSource.Id)
    (raw out : ByteArray) (left next : Balance)
    (ok : convert enabled buf oid raw left = some (out,next)) :
    left.bytes = next.bytes + (out.size - raw.size) ∧ left.modules = next.modules := by
  cases enabled
  · simp [convert] at ok
    simp [← ok.1,← ok.2]
  · simp [convert,Option.bind_eq_some_iff] at ok
    simpa using accounted ok.2

end Vnpm.Archive.GitIdent

namespace Vnpm.Archive.GitAttributes

open GitModules

theorem prepare_bound (f : Fields) (oid : Package.GitSource.Id)
    (raw out : ByteArray) (left next : Balance)
    (ok : prepare f oid raw left = some (out,next)) :
    out.size + next.bytes ≤ raw.size + left.bytes ∧ left.modules = next.modules := by
  obtain ⟨⟨mid,remaining⟩,first,second⟩ := Option.bind_eq_some_iff.mp ok
  obtain ⟨⟨lines,after⟩,eol,encoded⟩ := Option.bind_eq_some_iff.mp second
  have a := GitIdent.convert_accounted _ _ _ _ _ _ _ first
  have b := convert_accounted _ _ _ _ _ eol
  have c := GitLegacyEncoding.convert_accounted _ _ _ _ _ encoded
  omega

end Vnpm.Archive.GitAttributes
