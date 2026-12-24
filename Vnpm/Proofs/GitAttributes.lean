import Vnpm.Archive.GitAttributes
import Vnpm.Proofs.GitModules

namespace Vnpm.Archive.GitAttributes

open GitModules

theorem take_exact (path a b c x y z : String) (rest : List String) (f : Fields) (tail : List String)
    (h : take path (a :: "text" :: x :: b :: "crlf" :: y :: c :: "eol" :: z :: rest) =
      some (f,tail)) :
    a = path ∧ b = path ∧ c = path ∧ f = {text := x, crlf := y, eol := z} ∧ tail = rest := by
  simp [take] at h
  grind

theorem disabled (f : Fields) (other : f.eol ≠ "crlf") : mode f = .keep := by
  simp [mode,other]

theorem binary (f : Fields) (off : f.text = "unset") : mode f = .keep := by
  simp [mode,textMode,off]

theorem mixed_or_nul (s : Stats) (present : s.hasCR ∨ s.hasNul) :
    s.convertible = false := by
  rcases present with h | h <;> simp [Stats.convertible,h]

/-- A linefeed receives a preceding CR exactly when there wasn't one.
    No other byte is discarded or replaced. -/
def crlfSpec (previous : Bool) : List UInt8 → List UInt8
  | [] => []
  | b :: xs =>
    let more := b :: crlfSpec (b == 13) xs
    if b = 10 ∧ previous = false then 13 :: more else more

theorem write_spec (xs : List UInt8) (out : ByteArray) (prev : Bool) :
    (xs.foldl write (out,prev)).1.data.toList = out.data.toList ++ crlfSpec prev xs := by
  induction xs generalizing out prev with
  | nil => simp [crlfSpec]
  | cons b xs ih =>
    simp only [List.foldl_cons,write,ih,crlfSpec]
    by_cases need : b = 10 ∧ prev = false
    · simp [needsCR,need.1,need.2,ByteArray.data_push]
    · have no : needsCR prev b = false := by simp [needsCR]; grind
      simp [no,need,ByteArray.data_push]

theorem expand_spec (raw : ByteArray) :
    (expand raw).data.toList = crlfSpec false raw.data.toList := by
  rw [expand,← Array.foldl_toList,write_spec]
  rfl

theorem write_size (xs : List UInt8) (out : ByteArray) (s : Stats) :
    (xs.foldl write (out,s.previousCR)).1.size + s.bare =
      out.size + xs.length + (xs.foldl scan s).bare := by
  induction xs generalizing out s with
  | nil => simp
  | cons b xs ih =>
    let out' := if needsCR s.previousCR b then out.push 13 else out
    have h := ih (out'.push b) (scan s b)
    rw [List.foldl_cons,List.foldl_cons,List.length_cons]
    change (xs.foldl write (out'.push b, (scan s b).previousCR)).1.size + s.bare = _
    have grows : (out'.push b).size + s.bare = out.size + 1 + (scan s b).bare := by
      simp only [out',scan,ByteArray.size_push]
      split <;> simp only [ByteArray.size_push] <;> omega
    omega

theorem expand_size (raw : ByteArray) :
    (expand raw).size = raw.size + (raw.data.foldl scan {}).bare := by
  rw [expand,← Array.foldl_toList,← Array.foldl_toList]
  simpa using write_size raw.data.toList ByteArray.empty {}

theorem extra_bound (f : Fields) (raw : ByteArray) (nonzero : extra (mode f) raw ≠ 0) :
    (expand raw).size = raw.size + extra (mode f) raw := by
  rw [expand_size]
  unfold extra at *
  split at nonzero
  · contradiction
  · simp only [*] at *
    split at nonzero <;> simp_all

theorem convert_accounted (f : Fields) (raw out : ByteArray) (left next : Balance)
    (ok : convert f raw left = some (out,next)) :
    out.size = raw.size + extra (mode f) raw ∧
      out.size + next.bytes = raw.size + left.bytes ∧ next.modules = left.modules := by
  simp [convert,Option.bind_eq_some_iff] at ok
  obtain ⟨budget,rfl⟩ := ok
  have charged := accounted budget
  split
  · simp_all
  · have size := extra_bound f raw (by assumption)
    exact ⟨size,by omega,by omega⟩

theorem convert_reject (f : Fields) (raw : ByteArray) (left : Balance) :
    convert f raw left = none ↔ left.bytes < extra (mode f) raw := by
  simp [convert,Balance.reserve]

end Vnpm.Archive.GitAttributes
