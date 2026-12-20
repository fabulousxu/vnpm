import Vnpm.Lifecycle.AllowScripts

namespace Vnpm.Lifecycle.ScriptIdentity

open Package

theorem unknown_pinned (v : SemVer.Version) (text : String) (deny : Bool) :
    accepts (.version v) text none deny = deny := by simp [accepts]

theorem unknown_set (r : SemVer.Range) (text : String) (h : exact text)
    (nontrivial : bare text = false) (deny : Bool) :
    accepts (.range r) text none deny = deny := by simp [accepts,h,nontrivial]

theorem unknown_from_edge (s : Subject) (h : fromAddress s.resolved = none) (t : Trusted)
    (id : trusted s = some t) : t.version = none ∧ fromEdges s = some t.name := by
  cases he : fromEdges s with
  | none => simp [trusted,h,he] at id
  | some name =>
    simp [trusted,h,he] at id
    subst t
    simp

theorem alias_never (s : Subject) (req target : Spec.Request) (c : Spec.Constraint) (deny : Bool) :
    matchParsed s ⟨req,.alias target c⟩ deny = false := by rfl

theorem store_unresolved (s : Subject) (h : store s) (r : s.resolved = "") :
    sources s = [] := by simp [sources,h,r]

theorem suggested {s : Subject} {key : String} (h : sourceKey s = some key) :
    safeKey s.ctx key ∧ matchesKey s key := by
  simp only [sourceKey,Id.run] at h
  split at h
  · contradiction
  · simpa using List.find?_some h

end Vnpm.Lifecycle.ScriptIdentity

namespace Vnpm.Lifecycle.AllowScripts

open ScriptIdentity

theorem bundled (s : Subject) (h : s.bundled) (entries : Json.Fields) :
    verdict s entries = none := by simp [verdict,h]

theorem denied (s : Subject) (entries : Json.Fields) (h : s.bundled = false) :
    verdict s entries = some false ↔ ∃ e ∈ entries, hit s true e := by
  simp [verdict,h]

theorem permitted (s : Subject) (entries : Json.Fields) :
    verdict s entries = some true ↔ s.bundled = false ∧
      (∀ e ∈ entries, hit s true e = false) ∧ ∃ e ∈ entries, hit s false e := by
  simp [verdict]
  grind

theorem deny_wins (s : Subject) {entries : Json.Fields} {key : String}
    (mem : (key,.bool false) ∈ entries) (matchKey : matchesKey s key true) :
    verdict s entries ≠ some true := by
  intro h
  have no := (permitted s entries).mp h |>.2.1 (key,.bool false) mem
  simp [hit,matchKey] at no

theorem project_overrides (cli manifest rc : Validated) (hc : cli.entries = [])
    (hp : manifest.entries ≠ []) :
    (select cli manifest rc).entries = manifest.entries ∧
    (select cli manifest rc).source = some "package.json" := by
  simp [select,hc,hp]

theorem no_project_grants (ctx : Package.Spec.Context) (cfg : Config.Layers)
    (manifest other : Json) :
    resolve ctx cfg manifest true = resolve ctx cfg other true := by
  simp [resolve]

end Vnpm.Lifecycle.AllowScripts
