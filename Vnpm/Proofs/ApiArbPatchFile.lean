import Vnpm.Api.ArbPatchFile
import Vnpm.Proofs.PatchApply

namespace Vnpm.Api.ArbPatchFile

theorem hunk_roundtrip (h : Patch.Hunk) : decodeHunk (encodeHunk h) = some h := by
  have rows (xs : List String) : (xs.map Json.str).mapM Json.string? = some xs := by
    induction xs with
    | nil => rfl
    | cons x xs ih => simp [List.mapM_cons, Json.string?, ih]
  obtain ⟨n,xs⟩ := h
  change ((xs.toList.map Json.str).mapM Json.string?).bind
    (fun lines => some (Patch.Hunk.mk n lines.toArray)) = some ⟨n,xs⟩
  simp [rows]

theorem file_roundtrip (f : Patch.File) : decodeFile (encodeFile f) = some f := by
  have hunks (xs : List Patch.Hunk) : (xs.map encodeHunk).mapM decodeHunk = some xs := by
    induction xs with
    | nil => rfl
    | cons x xs ih => simp [List.mapM_cons, hunk_roundtrip, ih]
  cases f
  simp [decodeFile, encodeFile, hunks]

theorem parse_first (text message : String) (bad : Patch.parse text = .error message) :
    plan (.arr [.str "parse",.str text]) = .error {message} := by
  simp [plan, parse, bad]
  rfl

theorem inspect_unsafe (f : Patch.File) (msg : String) (bad : Patch.target f = .error msg) :
    plan (.arr [.str "inspect", encodeFile f]) =
      .error (failure "EPATCHUNSAFE" (Patch.label f) msg) := by
  simp [plan, file_roundtrip, inspect, resolve, bad]
  rfl

theorem recheck_unsafe (f : Patch.File) (msg s : String) (bad : Patch.target f = .error msg) :
    plan (.arr [.str "apply", encodeFile f, .str s]) =
      .error (failure "EPATCHUNSAFE" (Patch.label f) msg) := by
  simp [plan, file_roundtrip, edit, resolve, bad]
  rfl

theorem accepted_path (f : Patch.File) (action : String) (parts : List Json)
    (ok : inspect f = .ok (.arr [.str action,.arr parts])) :
    ∃ t : Patch.Target, Patch.target f = .ok (some t) ∧ action = operation t.kind ∧
      parts = t.path.parts.map Json.str ∧ Archive.safePath t.path.parts = true := by
  cases h : Patch.target f with
  | error e => simp [inspect, resolve, h, Except.mapError, bind, Except.bind] at ok
  | ok result =>
    cases result with
    | none => simp [inspect, resolve, h, Except.mapError, bind, Except.bind, pure, Except.pure] at ok
    | some t =>
      simp [inspect, resolve, h, Except.mapError, bind, Except.bind, pure, Except.pure, destination] at ok
      exact ⟨t,rfl,ok.1.symm,ok.2.symm,t.path.valid⟩

theorem exclusive_add (f : Patch.File) (t : Patch.Target) (old : String)
    (selected : Patch.target f = .ok (some t)) (add : t.kind = .create) :
    plan (.arr [.str "apply", encodeFile f, .str old]) =
      .error (failure "EPATCHFAILED" t.label ("patch adds a file that already exists: " ++ t.label)) := by
  simp [plan, file_roundtrip, edit, resolve, selected, Except.mapError, bind, Except.bind,
    Patch.creation_exclusive f t old add]

theorem delete_checked (f : Patch.File) (t : Patch.Target) (source : Option String)
    (selected : Patch.target f = .ok (some t)) (remove : t.kind = .delete)
    (ok : edit f source = .ok .null) :
    ∃ old new, source = some old ∧ Patch.apply old f = some new := by
  apply Patch.delete_verified f t source remove
  cases h : Patch.update f t source with
  | error e => simp [edit, resolve, selected, h, Except.mapError, bind, Except.bind] at ok
  | ok result =>
    cases result with
    | none => rfl
    | some value =>
      simp [edit, resolve, selected, h, Except.mapError, bind, Except.bind, pure, Except.pure] at ok

theorem modify_exact (f : Patch.File) (t : Patch.Target) (source out : String)
    (selected : Patch.target f = .ok (some t)) (modify : t.kind = .modify) :
    plan (.arr [.str "apply", encodeFile f, .str source]) = .ok (.str out) ↔
      Patch.apply source f = some out := by
  cases h : Patch.apply source f <;>
    simp [plan, file_roundtrip, edit, resolve, selected, Patch.update, modify, h,
      Except.mapError, bind, Except.bind, pure, Except.pure]

theorem create_exact (f : Patch.File) (t : Patch.Target) (out : String)
    (selected : Patch.target f = .ok (some t)) (create : t.kind = .create) :
    plan (.arr [.str "apply", encodeFile f, .null]) = .ok (.str out) ↔
      Patch.apply "" f = some out := by
  cases h : Patch.apply "" f <;>
    simp [plan, file_roundtrip, edit, resolve, selected, Patch.update, create, h,
      Except.mapError, bind, Except.bind, pure, Except.pure]

end Vnpm.Api.ArbPatchFile
