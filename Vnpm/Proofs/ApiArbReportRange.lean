import Vnpm.Api.ArbReportRange
import Vnpm.Proofs.Advisory

namespace Vnpm.Api.ArbReportRange
open Audit

theorem summary (a : Advisory) : decode (encode a) = .ok (some (a.exposure,a.updated)) := by
  have strings (xs : List String) : (xs.map Json.str).mapM Json.string? = some xs := by
    induction xs with
    | nil => rfl
    | cons x xs ih => simp [List.mapM_cons,ih,Json.string?]
  simp [encode,decode,strings,pure,Except.pure]
  rfl

theorem loaded (name id : String) (input pack cached : Json) (prior : Option Advisory) :
    (calculate name id input pack cached ((prior.map encode).getD .null)).toOption =
      (Advisory.load name id input pack prior cached).toOption.map packet := by
  cases prior with
  | none =>
    simp only [calculate,Option.map,Option.getD,decode,bind,Except.bind,Advisory.load]
    cases Advisory.compute name id input pack none cached <;> rfl
  | some a =>
    simp only [calculate,Option.map,Option.getD,summary,bind,Except.bind,Advisory.load]
    cases Advisory.compute name id input pack (some (a.exposure,a.updated)) cached <;> rfl

theorem failed (name id : String) (input pack cached : Json) (prior : Option Advisory)
    (e : Advisory.CalculationError)
    (err : Advisory.compute name id input pack (prior.map (fun a => (a.exposure,a.updated))) cached = .error e) :
    calculate name id input pack cached ((prior.map encode).getD .null) = .error (failure e) ∧
      Advisory.load name id input pack prior cached = .error e.message := by
  have ctx : decode ((prior.map encode).getD .null) =
      .ok (prior.map (fun a => (a.exposure,a.updated))) := by
    cases prior with
    | none => rfl
    | some a => exact summary a
  simp [calculate,ctx,Advisory.load,bind,Except.bind,Except.mapError,err]

theorem direct (raw v : String) (pack doc : Json) (spec : Option String) :
    check none raw v doc spec = (Policy.compile (Ranges.parse raw) none pack).check spec v := by
  rfl

theorem dependent (x : Exposure) (changed : Bool) (raw v : String) (pack : Json) (spec : Option String) :
    check (some (x,changed)) raw v
        ((Std.HashMap.ofList (pack.get "versions").fields)[v]?.getD .null) spec =
      (Policy.compile none (some x) pack).check spec v := by
  rw [Policy.dependency]
  rfl

theorem absent (x : Exposure) (updated : Bool) (raw v : String) :
    check (some (x,updated)) raw v .null none = false := by rfl

theorem version_spec (a : Advisory) (spec : String) (wanted : SemVer.Range)
    (ok : Ranges.parse spec = some wanted) :
    a.exposure.applies false (some spec) = false ↔
      ∃ v ∈ available a, (SemVer.parse v true).any wanted.test = true := by
  rw [Advisory.escape _ ok]
  simp [available,and_assoc]

theorem remembered (a : Advisory) (v : String) (b : Bool) (spec : Option String)
    (known : a.marks.observed[v]? = some b) : a.test v spec = b := by
  simp [Advisory.test,Survey.Marks.answer,known]

theorem recorded (a : Advisory) (v : String) (b : Bool)
    (known : a.marks.observed[v]? = some b) :
    (Json.arr [.str v,.bool b]) ∈ ((packet a).items[2]?.getD Json.null).items := by
  change (Json.arr [.str v,.bool b]) ∈
    a.marks.observed.toList.map (fun (key,value) => Json.arr [.str key,.bool value])
  exact List.mem_map.mpr ⟨(v,b),Std.HashMap.mem_toList_iff_getElem?_eq_some.mpr known,rfl⟩

end Vnpm.Api.ArbReportRange
