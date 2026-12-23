import Vnpm.Api.ArbIdealMissing
import Vnpm.Proofs.ApiArbIdealCandidate

namespace Vnpm.Api.ArbIdealMissing
open Package

def query (verify : Bool) (name wanted : String) (times : Json) (raw : Json.Fields) :=
  Json.arr [.bool verify,.str name,.str wanted,times,.obj raw]

theorem incomplete_iff (verify : Bool) (name : String) (raw : Json) :
    incomplete verify name raw = true ↔
      verify = false ∧ raw.text "name" = name ∧ Update.truthy (raw.get "version") = false := by
  simp [incomplete,and_assoc]

theorem inspect_iff (verify : Bool) (name wanted : String) (times : Json) (raw : Json.Fields) :
    plan (query verify name wanted times raw) = .ok .null ↔
      verify = true ∨ (Json.obj raw).text "name" ≠ name ∨
        Update.truthy ((Json.obj raw).get "version") = true := by
  simp only [query,plan,check]
  cases e : incomplete verify name (.obj raw)
  · have h := mt (incomplete_iff verify name (.obj raw)).mpr (by simp [e])
    simp [pure, Except.pure]
    grind
  · obtain ⟨h,n,v⟩ := (incomplete_iff ..).mp e
    cases t : Packument.target name wanted <;> simp [h,n,v,bind,Except.bind,pure,Except.pure]

theorem verify_strict (name wanted : String) (times : Json) (raw : Json.Fields) :
    plan (query true name wanted times raw) = .ok .null :=
  (inspect_iff ..).mpr (.inl rfl)

theorem result_iff (verify : Bool) (name wanted : String) (times pkg edits : Json) (raw : Json.Fields) :
    plan (query verify name wanted times raw) = .ok (.arr [pkg,edits]) ↔
      incomplete verify name (.obj raw) = true ∧ pkg = record name ∧
      ∃ target, Packument.target name wanted = .ok target ∧
        edits = .arr (PackRegistry.edits target times (.obj raw)) := by
  simp only [query,plan,check]
  cases e : incomplete verify name (.obj raw) <;> cases t : Packument.target name wanted <;>
    simp [bind,Except.bind,pure,Except.pure,eq_comm]

theorem only_name (verify : Bool) (name wanted : String) (times pkg edits : Json) (raw : Json.Fields)
    (ok : plan (query verify name wanted times raw) = .ok (.arr [pkg,edits]))
    (key : String) (other : key ≠ "name") :
    pkg.get? key = none := by
  rw [((result_iff ..).mp ok).2.1]
  simp [record,Json.get?,Json.fields,other]

theorem unparseable (name wanted : String) (times : Json) (raw : Json.Fields) (e : Error)
    (missing : incomplete false name (.obj raw) = true)
    (bad : Packument.target name wanted = .error e) :
    plan (query false name wanted times raw) = .error e := by
  simp [query,plan,check,missing,bad,bind,Except.bind]

theorem candidate_failure (verify : Bool) (name wanted : String) (times pkg edits : Json)
    (raw : Json.Fields) (ok : plan (query verify name wanted times raw) = .ok (.arr [pkg,edits]))
    (read : String → Bool) (registry : read "registry" = true)
    (version : read "missing" = !Update.truthy (pkg.get "version")) :
    ArbDecision.follow read (ArbIdealCandidate.rules.get "incomplete") = .bool true := by
  have absent := only_name _ _ _ _ _ _ _ ok "version" (by decide)
  rw [ArbIdealCandidate.wire_incomplete]
  simp [version,registry,Json.get,absent,Update.truthy]

theorem cli_error (verify : Bool) (name wanted root : String) (times pkg edits : Json)
    (raw : Json.Fields) (ok : plan (query verify name wanted times raw) = .ok (.arr [pkg,edits]))
    (q : Resolver.Candidate.Request) (registry : q.spec.registry = true) :
    (Resolver.Candidate.fromManifest root q name pkg).error =
      some ⟨"EINCOMPLETEMANIFEST","incomplete manifest for " ++ name ++ ", missing version"⟩ := by
  refine ArbIdealCandidate.failure_agrees root name q pkg registry ?_ _ _ rfl
  rw [((result_iff ..).mp ok).2.1]
  have fixed : Normalize.attributes (record name) true = record name := by
    unfold Normalize.attributes
    have missing : Update.truthy ((record name).get "version") = false := rfl
    simp [missing]
  unfold Normalize.common
  rw [fixed]
  rfl

end Vnpm.Api.ArbIdealMissing
