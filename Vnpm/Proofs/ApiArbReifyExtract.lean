import Vnpm.Api.ArbReifyExtract
import Vnpm.Proofs.ApiArbReifyPath

namespace Vnpm.Api.ArbReifyExtract
open ArbReifyPath

theorem target_iff (slot dest cache : String) :
    plan (.arr [.str "target",.str slot,.str dest,.str cache]) = .ok .null ↔
      ArbReifyLink.slot slot = true ∧ inside dest cache = false ∧ inside cache dest = false := by
  simp only [plan]
  split <;> simp_all [disjoint]

theorem cache_below (slot dest part : String) :
    plan (.arr [.str "target",.str slot,.str dest,.str (dest ++ "/" ++ part)]) = .error outside := by
  simp [plan,disjoint,inside]

theorem bin_one_name (base path : String) (ok : binFile base path = true) :
    ∃ name, path = base ++ "/.bin/" ++ name ∧ Archive.safePart name = true ∧
      name.toLower ≠ ".git" := by
  unfold binFile at ok
  split at ok
  · rename_i rest found
    exact ⟨rest.copy,String.eq_append_of_dropPrefix?_string_eq_some found,
      by simpa [ArbReifyContents.bin] using ok⟩
  · contradiction

theorem recursive_iff (slot path : String) :
    classify slot path = .ok true ↔ entry path = true ∧ tree slot path = true := by
  unfold classify
  split <;> simp_all
  split <;> simp_all

theorem unlink_iff (slot path : String) :
    classify slot path = .ok false ↔
      entry path = true ∧ tree slot path = false ∧ single slot path = true := by
  unfold classify
  split <;> simp_all
  split <;> simp_all

theorem below_slot (slot path : String) (ok : classify slot path = .ok true) :
    ∃ name, path = slot ++ "/" ++ name ∧ name ≠ "node_modules" ∧
      (Archive.safePart name = true ∨
        ∃ dep, name = "node_modules/" ++ dep ∧ Package.Name.validOld dep = true) := by
  have h := ((recursive_iff ..).mp ok).2
  unfold tree at h
  split at h
  · contradiction
  · rename_i rest found
    refine ⟨rest.copy,String.eq_append_of_dropPrefix?_string_eq_some found,?_⟩
    dsimp only at h
    split at h
    · contradiction
    · rename_i notModules
      refine ⟨by simpa using notModules,?_⟩
      split at h
      · rename_i dep depFound
        exact .inr ⟨dep.copy,String.eq_append_of_dropPrefix?_string_eq_some depFound,h⟩
      · exact .inl h

theorem safe_operand (slot path part : String) (kind : Bool) (ok : classify slot path = .ok kind)
    (mem : part ∈ path.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  apply components path part _ mem
  cases kind
  · exact ((unlink_iff ..).mp ok).1
  · exact ((recursive_iff ..).mp ok).1

theorem aligned (slot : String) (paths : List String) (kinds : List Bool)
    (ok : paths.mapM (classify slot) = .ok kinds) :
    paths.map (classify slot) = kinds.map Except.ok := by
  induction paths generalizing kinds with
  | nil =>
    simp [pure,Except.pure] at ok
    subst kinds
    rfl
  | cons path rest ih =>
    rw [List.mapM_cons] at ok
    cases h : classify slot path with
    | error => simp [h,bind,Except.bind] at ok
    | ok kind =>
      cases tail : rest.mapM (classify slot) with
      | error => simp [h,tail,bind,Except.bind] at ok
      | ok ks =>
        simp [h,tail,bind,Except.bind,pure,Except.pure] at ok
        subst kinds
        simp [h,ih _ tail]

theorem batch (slot : String) (paths : List String) (kinds : List Bool)
    (ok : cleanup slot paths = .ok kinds) :
    ArbReifyLink.slot slot = true ∧
    paths.map (classify slot) = kinds.map Except.ok := by
  unfold cleanup at ok
  split at ok
  · exact ⟨by assumption,aligned _ _ _ ok⟩
  · contradiction

theorem refuse_batch (slot : String) (paths : List String) (bad : String)
    (mem : bad ∈ paths) (reject : classify slot bad = .error outside) :
    cleanup slot paths = .error outside := by
  unfold cleanup
  split
  · induction paths with
    | nil => simp at mem
    | cons path rest ih =>
      rw [List.mapM_cons]
      rcases List.mem_cons.mp mem with rfl | later
      · simp [reject,bind,Except.bind]
      · cases h : classify slot path with
        | ok => simp [ih later,bind,Except.bind]
        | error e =>
          have : e = outside := by
            unfold classify at h
            split at h <;> simp_all
            split at h <;> simp_all
            split at h <;> simp_all
          simp [this,bind,Except.bind]
  · rfl

theorem preserve_modules (slot : String) :
    classify slot (slot ++ "/node_modules") ≠ .ok true := by
  intro hit
  obtain ⟨name,h,other,_⟩ := below_slot _ _ hit
  have splitName : slot ++ "/" ++ "node_modules" = slot ++ "/" ++ name := by
    rw [← h,String.append_assoc]
    rfl
  simp at splitName
  exact other splitName.symm

theorem encoded (slot : String) (paths : List String) :
    plan (.arr [.str "clean",.str slot,.arr (paths.map Json.str)]) =
      (cleanup slot paths).map (fun ks => .arr (ks.map Json.bool)) := by
  have decode : (paths.map Json.str).mapM Json.string? = some paths := by
    induction paths with
    | nil => rfl
    | cons p ps ih => simp [List.mapM_cons,Json.string?,ih]
  cases h : cleanup slot paths <;> simp [plan,decode,h,bind,Except.bind,pure,Except.pure,Except.map]

end Vnpm.Api.ArbReifyExtract
