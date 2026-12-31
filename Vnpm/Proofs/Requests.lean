import Vnpm.Resolver.Requests
import Vnpm.Proofs.Relative

namespace Vnpm.Resolver.Requests

open Graph Package

theorem names_only (ctx : Spec.Context) (raw : String) (update : Bool)
    (ok : checkName ctx raw update = .ok ()) :
    ∃ p, Spec.parse ctx raw = .ok p ∧ p.request.name = some raw := by
  cases h : Spec.parse ctx raw with
  | error e => simp [checkName, h, Except.mapError, bind, Except.bind] at ok
  | ok arg =>
    refine ⟨arg, rfl, ?_⟩
    simp [checkName, h, Except.mapError, bind, Except.bind, throw, throwThe, MonadExceptOf.throw] at ok
    split at ok <;> simp_all

theorem tag_resolved (target : Node) (p : Spec.Result) (doc : Json) (name version : String)
    (kind : p.type = "tag") (ok : resolvedSpec target p doc = .ok (name, version)) :
    version = doc.text "version" ∧ version ≠ "" := by
  unfold resolvedSpec at ok
  dsimp only at ok
  split at ok
  · contradiction
  simp [kind, pure, Except.pure] at ok
  split at ok
  · contradiction
  · simp_all

theorem beforeEdit_iff (c : Change) (s : Settings) (t : Tree) :
    c.beforeEdit s t = none ↔ c.add = [] ∧ c.remove = [] ∧ s.replacements = [] := by
  simp [Change.beforeEdit, and_assoc]

theorem unchanged_iff (c : Change) :
    c.mutates = false ↔ c.add = [] ∧ c.remove = [] ∧ c.updateAll = false ∧ c.update = [] := by
  simp [Change.mutates, and_assoc]

theorem path_resolved (target : Node) (p : Spec.Result) (doc : Json) (src : Spec.Local)
    (cwd value name spec : String) (kind : p.source = .path src)
    (fetch : src.fetch = Config.Path.absolute cwd value)
    (ok : resolvedSpec target p doc = .ok (name, spec)) :
    ∃ rel, spec = "file:" ++ rel ∧ Config.Path.absolute target.realpath rel = src.fetch := by
  have path : (p.type == "tag") = false := by
    simp only [Spec.Result.type, kind]
    split <;> decide
  refine ⟨Config.Path.relative target.realpath src.fetch, ?_, ?_⟩
  · simp [resolvedSpec, path, kind, pure, Except.pure] at ok
    exact ok.2.symm
  · rw [fetch, Config.Path.retarget]

theorem fromFile_resolved (target : Node) (p : Spec.Result) (doc : Json)
    (raw base home name spec : String) (kind : p.source = .path (Spec.fromFile raw base home))
    (ok : resolvedSpec target p doc = .ok (name, spec)) :
    ∃ rel, spec = "file:" ++ rel ∧
      Config.Path.absolute target.realpath rel = (Spec.fromFile raw base home).fetch := by
  have fetch : ∃ cwd value, (Spec.fromFile raw base home).fetch = Config.Path.absolute cwd value := by
    simp only [Spec.fromFile, Spec.location]
    split <;> exact ⟨_, _, rfl⟩
  obtain ⟨cwd,value,eq⟩ := fetch
  exact path_resolved target p doc _ cwd value name spec kind eq ok

theorem additionsFor_external (root : String) (target : Node) (own shared : List (String × String))
    (out : ∃ req ∈ own, external root target req.2 = true) :
    additionsFor root target own shared = own := by
  simp [additionsFor, List.any_eq_true, out]

theorem additionsFor_internal (root : String) (target : Node) (own shared : List (String × String))
    (inside : ∀ req ∈ own, external root target req.2 = false) :
    additionsFor root target own shared = shared := by
  unfold additionsFor
  split
  · next h =>
      obtain ⟨req,mem,yes⟩ := List.any_eq_true.mp h
      rw [inside req mem] at yes
      contradiction
  · rfl

/-- An external source at any requester depth must retain its own spelling. -/
theorem external_preserved (root : String) (target : Node) (p : Spec.Result) (doc : Json)
    (raw base home name spec : String) (own shared : List (String × String))
    (kind : p.source = .path (Spec.fromFile raw base home))
    (ok : resolvedSpec target p doc = .ok (name, spec)) (mem : (name,spec) ∈ own)
    (outside : let rel := Config.Path.relative root (Spec.fromFile raw base home).fetch
               rel = ".." ∨ rel.startsWith "../" = true) :
    additionsFor root target own shared = own := by
  obtain ⟨rel,rfl,path⟩ := fromFile_resolved target p doc _ _ _ _ _ kind ok
  apply additionsFor_external
  refine ⟨_,mem,?_⟩
  have start : ("file:" ++ rel).startsWith "file:" = true := by
    rw [String.startsWith_string_iff, String.toList_append]
    exact ⟨_,rfl⟩
  have drop : (("file:" ++ rel).drop 5).copy = rel := by
    apply String.toList_inj.mp
    rw [String.toList_copy_drop, String.toList_append]
    rfl
  simpa [external, start, drop, path] using outside

end Vnpm.Resolver.Requests
