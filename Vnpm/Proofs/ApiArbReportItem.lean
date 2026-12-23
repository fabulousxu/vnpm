import Vnpm.Api.ArbReportItem
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbReportItem
open ArbDecision Audit

theorem wire_direct (read : String → Bool) :
    follow read (rules.get "direct") =
      .bool (read "root" || read "workspace") := by
  change follow read (direct.encode id Json.bool) = _
  simp [direct,ArbNodeFlags.wire_any]

theorem wire_cached (read : String → Bool) :
    follow read (rules.get "cached") =
      .bool (read "simple" && read "same") := by
  change follow read (cached.encode id Json.bool) = _
  simp [cached,ArbNodeFlags.wire_any]

theorem wire_known (read : String → Bool) :
    follow read (rules.get "known") =
      .str (if read "member" then "yes" else if read "version" then "test" else "no") := by
  change follow read (known.encode id Json.str) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  simp [known,Tree.run]

theorem wire_propagate (read : String → Bool) :
    follow read (rules.get "propagate") = .bool (read "different" &&
      (read "never" || (read "normal" || ((read "object" && read "scalar") ||
        (read "object" && read "minor"))))) := by
  change follow read (propagate.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases h : read "different" <;>
    simp [propagate,ArbNodeFlags.requireAll_run,ArbNodeFlags.anyOf_run,Tree.run,h]

theorem shared_fix (read : String → Bool) (same : read "different" = false) :
    propagate.trace read = ["different"] ∧ follow read (rules.get "propagate") = .bool false := by
  rw [wire_propagate]
  simp [propagate,requireAll,Tree.trace,same]

def facts (next current : Fix) : String → Bool
  | "different" => next != current
  | "never" => next == .never
  | "normal" => current == .normal
  | "object" => match next with | .force .. => true | _ => false
  | "scalar" => match current with | .force .. => false | _ => true
  | _ => match current with | .force _ _ (some true) => false | _ => true

/-- In the CLI graph fixes are values. The live JS graph uses identity
    for the first observation and may distinguish two equal objects. -/
theorem cli_replace (next current : Fix) :
    follow (facts next current) (rules.get "propagate") = .bool (Remedy.replace next current) := by
  rw [wire_propagate]
  cases next <;> cases current <;> try rfl
  rename_i name version major
  cases major with
  | none => rfl
  | some b => cases b <;> rfl

theorem all_excluded (spec avoid : String) (versions : List String) :
    test spec avoid versions = true ↔ ∀ v ∈ versions,
      Ranges.matchesVersion (SemVer.Range.parse spec) v = true →
        Ranges.matchesVersion (Ranges.parse avoid) v = true := by
  simp [test,Remedy.permitted,Remedy.safe,List.any_eq_false]

theorem cli_spec (raw : String) (value : Json) (ok : request raw = .ok value) :
    value.string? = Remedy.target raw := by
  unfold request Remedy.target at *
  cases h : Package.Spec.parse ⟨"/","/"⟩ raw with
  | error => simp [h,Except.mapError,bind,Except.bind] at ok
  | ok s =>
    cases hs : s.source <;>
      simp [h,hs,Except.mapError,bind,Except.bind,pure,Except.pure] at ok <;> rw [← ok] <;>
      simp [hs,Except.toOption,Json.string?]

theorem raw_keys (xs : List String) (rs : List (String × SemVer.Version))
    (ok : xs.mapM parse = .ok rs) : rs.map Prod.fst = xs := by
  induction xs generalizing rs with
  | nil => simp [List.mapM_nil,pure,Except.pure] at ok; simp [← ok]
  | cons x xs ih =>
    cases hp : SemVer.parse x true with
    | none => simp [List.mapM_cons,parse,hp,bind,Except.bind] at ok
    | some v =>
      have p : parse x = .ok (x,v) := by simp [parse,hp]
      cases ht : xs.mapM parse with
      | error => simp [List.mapM_cons,p,ht,bind,Except.bind] at ok
      | ok rest =>
        simp [List.mapM_cons,p,ht,bind,Except.bind,pure,Except.pure] at ok
        simp [← ok,ih rest ht]

theorem preserved (xs out : List String) (ok : order xs = .ok out) : out.Perm xs := by
  match xs with
  | [] | [_] => cases ok; exact List.Perm.refl _
  | a :: b :: rest =>
    cases hb : parse b with
    | error => simp [order,hb,bind,Except.bind] at ok
    | ok rb =>
      cases ha : parse a with
      | error => simp [order,hb,ha,bind,Except.bind] at ok
      | ok ra =>
        cases ht : rest.mapM parse with
        | error => simp [order,hb,ha,ht,bind,Except.bind] at ok
        | ok tail =>
          simp [order,hb,ha,ht,bind,Except.bind,pure,Except.pure] at ok
          rw [← ok,← raw_keys (a :: b :: rest) (ra :: rb :: tail)
            (by simp [List.mapM_cons,ha,hb,ht,bind,Except.bind,pure,Except.pure])]
          exact List.Perm.map _ (List.mergeSort_perm _ _)

theorem invalid_second (a b raw : String) (rest : List String) (bad : SemVer.parse b true = none) :
    summarize (a :: b :: rest) raw = .error (ArbPatches.versionError "string" b) := by
  simp [summarize,order,parse,bad,bind,Except.bind]

end Vnpm.Api.ArbReportItem
