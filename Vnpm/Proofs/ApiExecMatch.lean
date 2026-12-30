import Vnpm.Api.ExecMatch
import Vnpm.Proofs.ApiArbEdge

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

theorem wire_rule (s : Spec.Result) (cache shallow : Bool) (read : String → Bool) :
    ArbDecision.follow read ((rule s cache shallow).encode Test.key Json.bool) =
      .bool ((rule s cache shallow).run (read ∘ Test.key)) :=
  ArbEdge.follow_correct _ Test.key Json.bool read (by intro v; rfl)

theorem named_observations (s : Spec.Result) (cache shallow : Bool) (read : Test → Bool) :
    (byNameRule s cache shallow).run read =
      ((!shallow || read .top) &&
       (s.request.rawSpec == "*" || (s.type == "version" && read .exact) ||
        (!cache && read .version))) := by
  by_cases star : s.request.rawSpec = "*" <;>
    by_cases exact : s.type = "version" <;>
    cases cache <;> cases shallow <;>
    simp [byNameRule,ArbDecision.Tree.run,star,exact] <;> grind

theorem source_observations (read : Test → Bool) :
    bySourceRule.run read = (read .resolved || read .realpath) ∧
    bySourceRule.trace read = .resolved :: (if read .resolved then [] else [.realpath]) := by
  cases h : read .resolved <;> simp [bySourceRule,ArbDecision.Tree.run,ArbDecision.Tree.trace,h]

/-- Inventory.query chooses candidates by package name. For every such
    candidate the live plan must implement the CLI's predicate. -/
theorem match_equivalence (s : Spec.Result) (cache shallow : Bool) (pkg : Json) (p : PackageView)
    (indexed : (if selectByName s cache then s.request.name else some (pkg.text "name")) = some p.name) :
    (rule s cache shallow).run (observe s pkg p) = eligible s cache shallow pkg p := by
  cases named : selectByName s cache
  · simp [named] at indexed
    rw [by_source_only shallow pkg p named]
    have same := indexed.symm
    have source := (source_observations (observe s pkg p)).1
    cases dir : s.type == "directory" <;> cases cache <;> cases empty : (pkg.text "_resolved").isEmpty <;>
      simp [rule,query,named,dir,bySource,source,observe,same,sameSource,ArbDecision.Tree.run,empty,bne]
  · simp [named] at indexed
    rw [by_name_only shallow pkg p named]
    simp [rule,query,named,named_observations,byName,indexed,observe,accepts]

theorem shallow_skip (s : Spec.Result) (cache : Bool) (read : Test → Bool)
    (named : selectByName s cache) (nested : read .top = false) :
    (rule s cache true).trace read = [.top] ∧ (rule s cache true).run read = false := by
  simp [rule,query,named,byNameRule,ArbDecision.Tree.trace,ArbDecision.Tree.run,nested]

theorem wildcard_stop (s : Spec.Result) (cache : Bool) (read : Test → Bool)
    (named : selectByName s cache) (any : s.request.rawSpec = "*") :
    (rule s cache false).trace read = [] ∧ (rule s cache false).run read = true := by
  simp [rule,query,named,byNameRule,any,ArbDecision.Tree.trace,ArbDecision.Tree.run]

theorem exact_stop (s : Spec.Result) (cache : Bool) (read : Test → Bool)
    (named : selectByName s cache) (version : s.type = "version")
    (specific : s.request.rawSpec ≠ "*") (hit : read .exact) :
    (rule s cache false).trace read = [.exact] ∧ (rule s cache false).run read = true := by
  simp [rule,query,named,byNameRule,version,specific,hit,ArbDecision.Tree.trace,ArbDecision.Tree.run]

theorem no_empty_source (url : String) :
    test (.arr [.str "source",.str url,.str ""]) = .ok (.bool false) := by rfl

theorem version_response (version range : String) :
    test (.arr [.str "version",.str version,.str range]) = .ok (.bool true) ↔
      ∃ r, SemVer.Range.parse range = some r ∧ r.satisfies version := by
  cases h : SemVer.Range.parse range <;> simp [test,accepts,h]

end Vnpm.Api.ExecMatch
