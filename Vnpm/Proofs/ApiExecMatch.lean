import Vnpm.Api.ExecMatch

namespace Vnpm.Api.ExecMatch

open Exec Package

theorem directory_source {s : Spec.Result} (dir : s.type = "directory") :
    s.registry = false := by
  unfold Spec.Result.type at dir
  unfold Spec.Result.registry
  cases h : s.source <;> simp [h] at dir ⊢
  rename_i c
  cases c <;> simp [Spec.Constraint.type] at dir

theorem first_iff (s : Spec.Result) (cache shallow : Bool) (pkg : Json)
    (vs : List PackageView) (i : Nat) :
    first s cache shallow pkg vs = some i ↔
      ∃ h : i < vs.length, eligible s cache shallow pkg vs[i] ∧
        ∀ j (hj : j < i), ¬eligible s cache shallow pkg (vs[j]'(Nat.lt_trans hj h)) := by
  exact List.findIdx?_eq_some_iff_getElem

theorem absent_iff (s : Spec.Result) (cache shallow : Bool) (pkg : Json) (vs : List PackageView) :
    first s cache shallow pkg vs = none ↔
      ∀ v ∈ vs, byName s cache shallow v = false ∧ bySource s cache pkg v = false := by
  simp [first,eligible]

theorem by_name_only {s : Spec.Result} {cache : Bool} (shallow : Bool) (pkg : Json)
    (v : PackageView) (h : selectByName s cache) :
    eligible s cache shallow pkg v = byName s cache shallow v := by
  simp [eligible,bySource,h]

theorem by_source_only {s : Spec.Result} {cache : Bool} (shallow : Bool) (pkg : Json)
    (v : PackageView) (h : selectByName s cache = false) :
    eligible s cache shallow pkg v = bySource s cache pkg v := by
  simp [eligible,byName,h]

theorem global_top {s : Spec.Result} {pkg : Json} {v : PackageView}
    (name : selectByName s false) (hit : eligible s false true pkg v) :
    v.top ∧ s.request.name = some v.name := by
  rw [by_name_only _ _ _ name] at hit
  simp [byName,name] at hit
  exact hit.1

theorem cache_version {s : Spec.Result} {pkg : Json} {v : PackageView}
    (name : selectByName s true) (notAny : s.request.rawSpec ≠ "*")
    (hit : eligible s true false pkg v) :
    s.type = "version" ∧ v.pid = s.request.raw := by
  rw [by_name_only _ _ _ name] at hit
  simp [byName,name,notAny] at hit
  exact hit.2

theorem cache_address {s : Spec.Result} {pkg : Json} {v : PackageView}
    (source : selectByName s true = false) (hit : eligible s true false pkg v) :
    v.name = pkg.text "name" ∧ pkg.text "_resolved" ≠ "" ∧
      (v.resolved = pkg.text "_resolved" ∨ v.realpath = pkg.text "_resolved") := by
  rw [by_source_only _ _ _ source] at hit
  simpa [bySource,source,and_assoc] using hit

theorem cache_directory {s : Spec.Result} {pkg : Json} {v : PackageView}
    (dir : s.type = "directory")
    (hit : eligible s true false pkg v) :
    pkg.text "_resolved" ≠ "" ∧
      (v.resolved = pkg.text "_resolved" ∨ v.realpath = pkg.text "_resolved") := by
  exact (cache_address (by simp [selectByName,directory_source dir]) hit).2

theorem local_directory (s : Spec.Result) (pkg : Json) (vs : List PackageView)
    (dir : s.type = "directory") :
    first s false false pkg vs = none := by
  simp [first,eligible,byName,bySource,selectByName,dir,directory_source dir]

theorem cli_miss (t : Graph.Tree) (s : Spec.Result) (cache shallow : Bool) (pkg : Json) :
    first s cache shallow pkg (t.all.map view) = none ↔
      installed t s cache shallow (some pkg) = none := by
  by_cases h : selectByName s cache
  · simp [first,installed,h,by_name_only _ _ _ h,matchesRequest]
  · have no := Bool.eq_false_iff.mpr h
    simp [first,installed,no,by_source_only _ _ _ no,matchesManifest]

end Vnpm.Api.ExecMatch
