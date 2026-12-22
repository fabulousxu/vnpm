import Vnpm.Api.Withdraw
import Vnpm.Proofs.Unpublish
import Vnpm.Proofs.ApiMembership

namespace Vnpm.Api.Withdraw

open Registry.Unpublish Package

theorem registry_only {spec : Spec.Result} {t : Target} (ok : target spec = .ok t) :
    (∃ c, spec.source = .registry c) ∧ spec.request.name = some t.name ∧
      t.spec = spec.format ∧ (∀ v, t.version = some v → spec.type = "version" ∧ spec.request.rawSpec = v) := by
  unfold target at ok
  split at ok <;> try contradiction
  split at ok <;> try contradiction
  dsimp only at ok
  split at ok
  · contradiction
  · split at ok
    · cases ok; simp_all
    · split at ok
      · contradiction
      · cases ok; simp_all

theorem str_match (j : Json) (v : String) : j.string? = some v ↔ j = .str v := by
  cases j <;> simp [Json.string?]

theorem single_identity {pkg : Json} {name v : String} (yes : single name v pkg = true) :
    pkg.get "name" = .str name ∧ pkg.get "version" = .str v ∧
      (pkg.get "dist-tags").get "latest" = .str v ∧
      ∀ entry ∈ (pkg.get "dist-tags").fields, entry.2 = .str v := by
  simp only [single, Bool.and_eq_true, beq_iff_eq, str_match, List.all_eq_true] at yes
  exact ⟨yes.1.1.1.1,yes.1.1.1.2,yes.1.1.2,yes.1.2⟩

theorem dry_run (t : Target) (base : String) (pkg : Json) :
    prepare t base pkg true = .ok .skip := by
  simp [prepare,action,bind,Except.bind,pure,Except.pure,commit]

theorem version_action (t : Target) (pkg : Json) (v : String) (wanted : t.version = some v)
    (dry : Bool) (op : Action) (ok : action t pkg dry = .ok op) (write : op ≠ .skip) :
    dry = false ∧ ∃ vs, available pkg = .ok vs ∧
      ((vs = [] ∧ single t.name v pkg = true ∧ op = .removeAll) ∨
       (Update.truthy ((pkg.get "versions").get v) = true ∧
        ((vs.length = 1 ∧ op = .removeAll) ∨ (vs.length > 1 ∧ op = .revise v)))) := by
  unfold action at ok
  split at ok
  · cases ok; contradiction
  · rename_i run
    simp only [wanted] at ok
    obtain ⟨vs,valid,step⟩ := (bound_success ..).mp ok
    refine ⟨by simpa using run,vs,valid,?_⟩
    split at step
    · split at step
      · cases step; simp_all
      · contradiction
    · rename_i nonempty
      split at step
      · cases step; contradiction
      · rename_i found
        right
        refine ⟨by simpa using found,?_⟩
        split at step
        · cases step; simp_all
        · rename_i notOne
          cases step
          have nz : 0 < vs.length := by cases vs <;> simp_all
          have ne : vs.length ≠ 1 := by simpa using notOne
          exact .inr ⟨by omega,rfl⟩

theorem whole {t : Target} {base : String} {pkg : Json} {dry : Bool} {rev : String}
    (ok : prepare t base pkg dry = .ok (.whole rev)) :
    action t pkg dry = .ok .removeAll ∧ revision t.name pkg = .ok rev ∧ safeRevision rev = true := by
  obtain ⟨op,sel,h⟩ := (bound_success ..).mp ok
  cases op with
  | skip => simp [commit] at h
  | revise v => simp [commit,bound_success,pure,Except.pure] at h
  | removeAll =>
    cases eq : revision t.name pkg <;> simp [commit,eq,Except.mapError,pure,Except.pure,bind,Except.bind] at h
    subst rev
    exact ⟨sel,rfl,(revision_safe eq).2⟩

theorem whole_guard {t : Target} {base v rev : String} {pkg : Json} {dry : Bool}
    (wanted : t.version = some v) (ok : prepare t base pkg dry = .ok (.whole rev)) :
    (available pkg = .ok [] ∧ single t.name v pkg = true) ∨
    ∃ vs, available pkg = .ok vs ∧ vs.length = 1 ∧
      Update.truthy ((pkg.get "versions").get v) = true := by
  obtain ⟨_,vs,valid,shape⟩ := version_action t pkg v wanted dry _ (whole ok).1 (by decide)
  rcases shape with ⟨rfl,yes,_⟩ | ⟨hit,⟨one,_⟩|⟨_,bad⟩⟩
  · exact .inl ⟨valid,yes⟩
  · exact .inr ⟨vs,valid,one,hit⟩
  · contradiction

theorem update {t : Target} {base : String} {pkg body : Json} {dry : Bool} {rev file : String}
    (ok : prepare t base pkg dry = .ok (.update rev body file)) :
    ∃ v, action t pkg dry = .ok (.revise v) ∧ revision t.name pkg = .ok rev ∧
      rewrite pkg v = .ok body ∧ tarball base t.name v pkg = .ok file := by
  obtain ⟨op,sel,h⟩ := (bound_success ..).mp ok
  cases op with
  | skip => simp [commit] at h
  | removeAll => simp [commit,bound_success,pure,Except.pure] at h
  | revise v =>
    refine ⟨v,sel,?_⟩
    cases h₁ : revision t.name pkg <;> simp [commit,h₁,Except.mapError,bind,Except.bind] at h
    cases h₂ : rewrite pkg v <;> simp [h₂] at h
    cases h₃ : tarball base t.name v pkg <;> simp [h₃,pure,Except.pure] at h
    simp_all

theorem selected_version {t : Target} {pkg : Json} {dry : Bool} {v : String}
    (ok : action t pkg dry = .ok (.revise v)) :
    dry = false ∧ t.version = some v ∧
      ∃ vs, available pkg = .ok vs ∧ vs.length > 1 := by
  cases wanted : t.version with
  | none => cases dry <;> simp [action,wanted,pure,Except.pure] at ok
  | some w =>
    obtain ⟨run,vs,valid,shape⟩ := version_action t pkg w wanted dry _ ok (by simp)
    rcases shape with ⟨_,_,bad⟩ | ⟨_,⟨_,bad⟩|⟨length,same⟩⟩
    · contradiction
    · contradiction
    · cases same
      exact ⟨run,rfl,vs,valid,length⟩

theorem update_effect {t : Target} {base : String} {pkg body : Json} {dry : Bool} {rev file : String}
    (ok : prepare t base pkg dry = .ok (.update rev body file)) :
    safeRevision rev = true ∧ ∃ v, t.version = some v ∧ file ∈ conventional t.name v ∧
      (body.get "versions").get? v = none ∧ body.get? "_revisions" = none ∧
      body.get? "_attachments" = none ∧ ∀ k, k ≠ v →
        (body.get "versions").get? k = (pkg.get "versions").get? k := by
  obtain ⟨v,sel,r,w,p⟩ := update ok
  obtain ⟨⟨deleted,history,attachments⟩,others⟩ := rewritten w
  exact ⟨(revision_safe r).2,v,(selected_version sel).2.1,same_tarball p,
    deleted,history,attachments,others⟩

theorem removal {t : Target} {pkg : Json} {file path : String}
    (ok : finish t file pkg = .ok path) :
    ∃ v rev, t.version = some v ∧ file ∈ conventional t.name v ∧
      (pkg.get "versions").get? v = none ∧ safeRevision rev = true ∧ rev = pkg.text "_rev" ∧
      path = suffix ("/" ++ file) rev := by
  unfold finish at ok
  split at ok <;> try contradiction
  rename_i v wanted
  split at ok <;> try contradiction
  rename_i allowed
  cases check : confirmation t.name v pkg <;>
    simp [check,Except.mapError,bind,Except.bind,pure,Except.pure] at ok
  obtain ⟨revisionOK,absent⟩ := confirmed check
  obtain ⟨source,safe⟩ := revision_safe revisionOK
  exact ⟨v,_,wanted,by simpa using allowed,absent,safe,source,ok.symm⟩

theorem still_present (t : Target) (pkg : Json) (file path v : String) (wanted : t.version = some v)
    (live : ((pkg.get "versions").get? v).isSome = true) : finish t file pkg ≠ .ok path := by
  intro ok
  obtain ⟨w,_,same,_,gone,_⟩ := removal ok
  have eq : w = v := Option.some.inj (same.symm.trans wanted)
  subst w
  simp [gone] at live

end Vnpm.Api.Withdraw
