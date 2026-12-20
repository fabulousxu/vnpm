import Vnpm.Runtime.Manifests
import Vnpm.Install.Options

namespace Vnpm.Runtime.Manifests

open Resolver Registry

theorem refusal_before_cache (cfg : Config.Layers) (q : Candidate.Request) (j : Journal)
    (d : SourcePolicy.Denial) (denied : SourcePolicy.check cfg q.spec q.root = some d) :
    action cfg q j = .refuse d := by
  simp [action, denied]

theorem cached_permitted (cfg : Config.Layers) (q : Candidate.Request) (j : Journal) (pkg : Json)
    (hit : action cfg q j = .reuse pkg) :
    SourcePolicy.check cfg q.spec q.root = none ∧ q.link = false ∧ q.full = true ∧
      j.manifests[cacheKey q.spec]? = some pkg := by
  unfold action at hit
  split at hit
  · contradiction
  split at hit
  · contradiction
  split at hit <;> simp_all

theorem alias_cutoff (c : HttpClient.Client) (target : Package.Spec.Request) (now : Int)
    (foreignName : ReleasePolicy.exempt (target.name.getD "") (ReleasePolicy.patterns c.cfg) = false) :
    (options c target now).before = ReleasePolicy.cutoff c.cfg now := by
  simp [options, ReleasePolicy.options, foreignName]

end Vnpm.Runtime.Manifests

namespace Vnpm.Install

theorem global_shallow (cfg : Config.Layers) (global : cfg.isGlobal = true) :
    strategy cfg = .shallow := by
  simp [strategy, global]

theorem update_save_requires_explicit (cfg : Config.Layers) (on : save cfg "update" = true) :
    cfg.flag "save" = true ∧ ∃ source value, cfg.find "save" = some (source, value) ∧
    source ≠ .defaults := by
  cases h : cfg.find "save" with
  | none => simp [save, h] at on
  | some p =>
    obtain ⟨source, value⟩ := p
    simp [save, h] at on
    refine ⟨on.2, source, value, rfl, ?_⟩
    intro h
    subst source
    have bad := on.1
    contradiction

end Vnpm.Install
