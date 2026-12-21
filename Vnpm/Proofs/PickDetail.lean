import Vnpm.Runtime.TreeResolve
import Vnpm.Registry.PickDetail

namespace Vnpm.Registry.Pick

variable (doc : Json) (opts : Options) (e : Error) (d : Detail)

theorem detail_source (h : detail doc opts e = some d) :
    e.kind = some d.kind ∧ e.wanted = some d.wanted ∧ d.defaultTag = opts.defaultTag ∧
    d.before = opts.before ∧ d.versions = (doc.get "versions").fields.map Prod.fst ∧
    d.tags = doc.get? "dist-tags" := by
  cases hk : e.kind <;> cases hw : e.wanted <;>
    simp [detail, hk, hw] at h
  subst d
  exact ⟨rfl,rfl,rfl,rfl,rfl,rfl⟩

theorem visible_version (h : detail doc opts e = some d) (v : String) (mem : v ∈ d.versions) :
    ∃ pkg, (v,pkg) ∈ (doc.get "versions").fields := by
  rw [(detail_source _ _ _ _ h).2.2.2.2.1] at mem
  simpa using mem

theorem unpublished_not_listed (h : detail doc opts e = some d) (v : String)
    (miss : ∀ pkg, (v,pkg) ∉ (doc.get "versions").fields) : v ∉ d.versions := by
  intro mem
  obtain ⟨pkg,evidence⟩ := visible_version _ _ _ _ h _ mem
  exact miss pkg evidence

theorem no_candidates_requested (c : Catalog) (range kind requested : String) (reason : Error)
    (h : c.inRange range kind requested = .error reason) :
    c.available = [] ∧ reason.code = "ENOVERSIONS" ∧ reason.kind = some kind ∧
    reason.wanted = some requested := by
  unfold Catalog.inRange at h
  split at h <;> try contradiction
  split at h <;> try contradiction
  dsimp only at h
  split at h <;> try contradiction
  next empty =>
    have same : reason = ⟨"ENOVERSIONS", "No versions available for " ++ c.name, some kind, some requested⟩ :=
      (Except.error.inj h).symm
    subst reason
    exact ⟨List.isEmpty_iff.mp empty,rfl,rfl,rfl⟩

theorem no_candidates (c : Catalog) (range kind : String) (reason : Error)
    (h : c.inRange range kind = .error reason) :
    c.available = [] ∧ reason.code = "ENOVERSIONS" ∧ reason.kind = some kind ∧
    reason.wanted = some range :=
  no_candidates_requested c range kind range reason h

theorem cutoff_fallback (c : Catalog) (tag label : String) (spec : Package.Spec.Result)
    (reason : Error) (explicit : tag.isEmpty = false)
    (parsed : c.spec tag = .ok spec) (isTag : spec.source = .registry (.tag label))
    (tooLate : c.eligible (c.tags.text tag) = false)
    (failed : c.select tag = .error reason) :
    reason.wanted = some ("<=" ++ c.tags.text tag) ∧ reason.kind = some "range" := by
  simp [Catalog.select,explicit,parsed,bind,Except.bind,isTag,tooLate] at failed
  have h := no_candidates _ _ _ _ failed
  exact ⟨h.2.2.2,h.2.2.1⟩

end Vnpm.Registry.Pick

namespace Vnpm.Arborist.Plan

theorem tag_or_latest (o : Options) :
    defaultTag o = "latest" ∨ defaultTag o = o.arb.text "defaultTag" := by
  simp only [defaultTag]
  split <;> simp

theorem nonempty_default (o : Options) : defaultTag o ≠ "" := by
  simp only [defaultTag]
  split <;> simp_all

end Vnpm.Arborist.Plan

namespace Vnpm.Arborist.Log

theorem displayed_count (versions : List String) :
    (shownVersions versions).1.length + (shownVersions versions).2 = versions.length := by
  simp only [shownVersions,List.length_take]
  omega

theorem displayed_prefix (versions : List String) :
    (shownVersions versions).1 <+: versions ∧ (shownVersions versions).1.length ≤ 100 := by
  exact ⟨List.take_prefix .., by simp only [shownVersions,List.length_take]; omega⟩

end Vnpm.Arborist.Log

namespace Vnpm.Runtime.TreeResolve

theorem preserve_selection (d : Registry.Pick.Detail) :
    (safeDetail d).before = d.before ∧ (safeDetail d).versions.length = d.versions.length ∧
    (safeDetail d).kind = d.kind := by
  simp [safeDetail]

end Vnpm.Runtime.TreeResolve
