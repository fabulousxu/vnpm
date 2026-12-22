import Vnpm.Proofs.ApiGitFallback

namespace Vnpm.Api.PackGitFallback

open Vnpm.Archive

theorem no_gzip (bytes : ByteArray) (a : bytes[0]? = some 31) (b : bytes[1]? = some 139) :
    unrecognized bytes = false := by
  simp [unrecognized,a,b]

theorem no_entry (bytes : ByteArray) (first : Tar.Header)
    (ok : Tar.header (bytes.extract 0 Tar.block) = some first) :
    unrecognized bytes = false := by
  simp [unrecognized,ok]

theorem nonempty (bytes : ByteArray) (ok : unrecognized bytes = true) :
    bytes.isEmpty = false ∧ (bytes.extract 0 Tar.block).data.any (· != 0) = true := by
  simp only [unrecognized,Bool.and_eq_true] at ok
  exact ⟨by simpa using ok.1.1.1,ok.1.2⟩

theorem retry_reason (bytes : ByteArray) (message : String) :
    (archiveError bytes message).details ≠ [] ↔
      message = "invalid tar header" ∧ unrecognized bytes = true := by
  unfold archiveError
  simp

theorem recognized_stop (bytes : ByteArray) (first : Tar.Header) (message : String)
    (ok : Tar.header (bytes.extract 0 Tar.block) = some first) :
    (archiveError bytes message).details = [] := by
  simp [archiveError,no_entry bytes first ok]

theorem other_errors (bytes : ByteArray) (message : String)
    (other : message ≠ "invalid tar header") :
    (archiveError bytes message).details = [] := by
  simp [archiveError,other]

theorem fallback_format (raw : Json) (bytes : ByteArray) (t : PackGitNetwork.Transfer) :
    fallback (.arr [raw,.null]) bytes = .ok t ↔
      (bytes.size ≤ Tar.block ∧ unrecognized bytes = true) ∧ recover raw = .ok t := by
  simp [fallback]
  split
  · rename_i accept
    simp [accept]
  · rename_i refuse
    simp only [reduceCtorEq, false_iff, not_and]
    intro invalid _
    exact refuse invalid

theorem separate (raw : Json) (status : String) (bytes : ByteArray) (body : bytes.isEmpty = false) :
    fallback (.arr [raw,.str status]) bytes = .error invalid := by
  simp [fallback,body]

end Vnpm.Api.PackGitFallback
