import Vnpm.Api.ArbReportCache
import Vnpm.Proofs.ApiStore

namespace Vnpm.Api.ArbReportCache
open Audit

theorem key_iff (name a b : String) :
    Advisory.cacheKey name a = Advisory.cacheKey name b ↔ a = b := by
  simp [Advisory.cacheKey]

theorem entry_fields (name id text integrity : String) (time : Int) :
    let entry := Advisory.entry (Advisory.cacheKey name id) text integrity time
    entry.key = Advisory.cacheKey name id ∧ entry.size = some (Utf16.length text) ∧
      entry.integrity = integrity ∧ entry.time = time ∧ entry.metadata = none := by
  exact ⟨rfl,rfl,rfl,rfl,rfl⟩

theorem read_iff (root name id : String) (j : Job) :
    job root name id .null = .ok j ↔ Pack.absolute root = true ∧ root ≠ "/" ∧
      name ≠ "" ∧ id ≠ "" ∧ j = ⟨root,Advisory.cacheKey name id,none⟩ := by
  cases h : PackStore.location root with
  | error err =>
    have bad : ¬(Pack.absolute root = true ∧ root ≠ "/") := by
      rw [← PackStore.location_ok root ()]
      simp [h]
    simp [job,h,bind,Except.bind]
    grind
  | ok u =>
    obtain ⟨a,b⟩ := (PackStore.location_ok _ _).mp h
    simp [job,h,a,b,bind,Except.bind,pure,Except.pure,throw,throwThe,MonadExceptOf.throw]
    grind

theorem write_iff (root name id text : String) (j : Job) :
    job root name id (.str text) = .ok j ↔
      Pack.absolute root = true ∧ root ≠ "/" ∧ name ≠ "" ∧ id ≠ "" ∧
      (∃ obj, Json.parse text = .ok (.obj obj) ∧
        (Json.obj obj).get "name" == .str name ∧ (Json.obj obj).get "id" == .str id) ∧
      j = ⟨root,Advisory.cacheKey name id,some text⟩ := by
  cases h : PackStore.location root with
  | error err =>
    have bad : ¬(Pack.absolute root = true ∧ root ≠ "/") := by
      rw [← PackStore.location_ok root ()]
      simp [h]
    simp [job,h,bind,Except.bind]
    grind
  | ok u =>
    obtain ⟨a,b⟩ := (PackStore.location_ok _ _).mp h
    cases hp : Json.parse text with
    | error => simp [job,h,a,b,hp,bind,Except.bind,throw,throwThe,MonadExceptOf.throw]
    | ok data =>
      cases data <;> simp [job,h,a,b,hp,bind,Except.bind,pure,Except.pure,throw,throwThe,MonadExceptOf.throw]
      simp only [bne]
      grind

variable {m : Type → Type} [Monad m] (request : Json)
    (validate : String → m Bool) (read : String → String → m Result)
    (write : String → String → String → m Result)

theorem invalid_no_io (err : Error) (bad : decode request = .error err) :
    execute request validate read write = pure (.error invalid) := by simp [execute,bad]

variable [LawfulMonad m]

theorem rejected_directory (j : Job) (ok : decode request = .ok j)
    (bad : validate j.root = pure false) :
    execute request validate read write =
      pure (.error {code := "EUNSAFECACHE",message := "Invalid report cache directory"}) := by
  simp [execute,ok,bad]

theorem read_only (j : Job) (ok : decode request = .ok j) (pass : validate j.root = pure true)
    (absent : j.text = none) : execute request validate read write = read j.root j.key := by
  simp [execute,ok,pass,absent]

theorem exact_write (j : Job) (ok : decode request = .ok j) (pass : validate j.root = pure true)
    (text : String) (data : j.text = some text) :
    execute request validate read write = write j.root j.key text := by
  simp [execute,ok,pass,data]

end Vnpm.Api.ArbReportCache
