import Vnpm.Api.DiffTarball
import Vnpm.Archive.Installed

namespace Vnpm.Archive.Installed

theorem round_trip (xs : Array Member) (bound : Nat) (data : ByteArray)
    (ok : write xs bound = .ok data) :
    data.size ≤ bound ∧ inspect data = .ok (xs.map Member.view) ∧
      ∀ m ∈ xs, admissible m = true := by
  unfold write at ok
  split at ok
  · contradiction
  · rename_i valid
    split at ok
    · contradiction
    split at ok
    · contradiction
    split at ok
    · rename_i read decoded cert
      cases ok
      refine ⟨cert.1,by rw [decoded,cert.2],?_⟩
      simp at valid
      intro m mem
      obtain ⟨i,range,rfl⟩ := Array.mem_iff_getElem.mp mem
      exact valid i range
    · contradiction

theorem emitted_link (xs : Array Member) (bound : Nat) (data : ByteArray)
    (ok : write xs bound = .ok data) (path : Path) (mode : Nat) (target : String)
    (mem : Member.mk path mode (.symbolic target) ∈ xs) :
    target ≠ "" ∧ target.startsWith "/" = false ∧
      relative (path.parts.length - 1) (target.splitOn "/") = true := by
  have valid := (round_trip _ _ _ ok).2.2 _ mem
  simp [admissible,safeLink] at valid
  exact ⟨valid.2.1.1,by simpa using valid.2.1.2,valid.2.2⟩

theorem parent_limit (rest : List String) : relative 0 (".." :: rest) = false := by
  simp [relative]

theorem regular (path : Path) (mode : Nat) (bytes : ByteArray) :
    (Member.mk path mode (.file bytes)).view =
      ("package/" ++ path.text, mode, 48, "", bytes) := by
  simp [Member.view,Member.directory,Member.label,Payload.kind,Payload.target,Payload.bytes]

theorem hard_link (path original : Path) (mode : Nat) :
    (Member.mk path mode (.hard original)).view =
      ("package/" ++ path.text,mode,49,"package/" ++ original.text,ByteArray.empty) := by
  simp [Member.view,Member.directory,Member.label,Payload.kind,Payload.target,Payload.bytes]

theorem directory (path : Path) (mode : Nat) :
    (Member.mk path mode .directory).view =
      ("package/" ++ path.text ++ "/",mode,53,"",ByteArray.empty) := by
  simp [Member.view,Member.directory,Member.label,Payload.kind,Payload.target,Payload.bytes]

theorem target_depth (p : Path) (n : Nat) (rest : List String)
    (excess : p.parts.length ≤ n) (nonempty : 0 < n) :
    relative (p.parts.length - 1) (List.replicate n ".." ++ rest) = false := by
  suffices ∀ d : Nat, d < n → relative d (List.replicate n ".." ++ rest) = false by
    exact this _ (by omega)
  clear nonempty excess
  induction n with
  | zero => omega
  | succ n ih =>
    intro d hd
    rw [List.replicate_succ, List.cons_append, relative]
    by_cases h : d = 0
    · simp [h]
    · simp [ih (d-1) (by omega)]

end Vnpm.Archive.Installed

namespace Vnpm.Api.DiffTarball

open Package

theorem installation_iff (top : String) (s : Spec.Result) (dir : String) :
    installation top s = some dir ↔
      ∃ p, s.source = .path p ∧ p.archive = false ∧ p.fetch = dir ∧
        Pack.absolute dir = true ∧ Diff.installedPath top dir = true := by
  unfold installation
  cases h : s.source <;> simp
  rename_i p
  by_cases eq : p.fetch = dir
  · subst dir
    simp [and_assoc]
  · simp [eq]

theorem registry_iff (ctx : Spec.Context) (name : String) :
    registry ctx name = true ↔ name ≠ "" ∧
      ∃ spec, Spec.parse ctx name = .ok spec ∧ spec.registry = true := by
  cases h : Spec.parse ctx name <;> simp [registry,h,Except.toOption]

theorem authorized (top dir : String) (bins : Json) (req : Job)
    (ok : installed top dir bins = .ok req) :
    req.dir = dir ∧ Pack.absolute top = true ∧ Pack.absolute dir = true ∧
      Diff.installedPath top dir = true := by
  unfold installed at ok
  split at ok
  · contradiction
  · split at ok
    · rename_i h
      simp at h
      obtain ⟨_,_,_,_,_,atSlot⟩ := (installation_iff _ _ _).mp h.2
      cases ok
      exact ⟨rfl,h.1.1,h.1.2,atSlot⟩
    · contradiction

open Vnpm.Archive.Installed

theorem empty (limit : Nat) : emit #[] limit = .error noPaths := rfl

theorem delivered (files : Array Member) (bound : Nat) (packet : Wire.Packet)
    (ok : emit files bound = .ok packet) :
    files.isEmpty = false ∧ packet.body.size ≤ bound ∧
      inspect packet.body = .ok (files.map Member.view) := by
  unfold emit at ok
  split at ok
  · contradiction
  · rename_i notEmpty
    split at ok
    · contradiction
    · rename_i data written
      cases ok
      have verified := round_trip files bound data written
      exact ⟨by simpa using notEmpty, verified.1, verified.2.1⟩

end Vnpm.Api.DiffTarball
