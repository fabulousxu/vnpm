import Vnpm.Runtime.Manifests
import Vnpm.Proofs.Object
import Vnpm.Proofs.ApiArbPackumentCache
import Vnpm.Install.Options

namespace Vnpm.Runtime.Manifests

open Resolver Registry

theorem git_install_address (s : GitPrepare.Snapshot) :
    (s.manifest true).text "_resolved" = s.authority := by
  simp [GitPrepare.Snapshot.manifest, Json.text, Json.get, Json.get_set, Json.string?]

theorem git_install_metadata (s : GitPrepare.Snapshot) (key : String) (other : key ≠ "_resolved") :
    (s.manifest true).get? key = s.pkg.get? key := by
  simp [GitPrepare.Snapshot.manifest,Json.get_set_other other]

theorem git_public_metadata (s : GitPrepare.Snapshot) :
    s.manifest false = s.pkg := by rfl

open Api.ArbPackumentCache in
theorem remember_bypass_iff (docs : Graph.Map Json) (k : String) (doc : Json) :
    (remember docs k doc)[k]? = none ↔ band.run (readSize (documentSize doc)) = .bypass := by
  rw [bypass_exact]
  unfold remember
  dsimp only
  split <;> simp <;> omega

theorem remember_known (docs : Graph.Map Json) (k : String) (doc : Json)
    (lo : 0 < documentSize doc) (hi : documentSize doc < Api.ArbPackumentCache.large) :
    (remember docs k doc)[k]? = some doc := by
  simp [remember, lo, hi]

theorem remember_other (docs : Graph.Map Json) (k other : String) (doc : Json) (h : k ≠ other) :
    (remember docs k doc)[other]? = docs[other]? := by
  unfold remember
  dsimp only
  split <;> simp [Std.HashMap.getElem?_insert, Std.HashMap.getElem?_erase, h]

theorem refusal_before_cache (cfg : Config.Layers) (q : Candidate.Request) (j : Journal)
    (d : SourcePolicy.Denial) (denied : SourcePolicy.check cfg q.spec q.root = some d) :
    action cfg q j = .refuse d := by
  simp [action, denied]

theorem cached_permitted (cfg : Config.Layers) (q : Candidate.Request) (j : Journal) (pkg : Json)
    (hit : action cfg q j = .reuse pkg) :
    SourcePolicy.check cfg q.spec q.root = none ∧ q.link = false ∧ q.full = true ∧
      j.manifests[key q]? = some pkg := by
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

theorem enqueue_order {α : Type} (cores : Nat) (pending : List α) (job : α) :
    (enqueue cores pending job).1.toList ++ (enqueue cores pending job).2 = pending ++ [job] := by
  unfold enqueue
  dsimp only
  split
  · rfl
  · cases pending <;> rfl

theorem enqueue_refill {α : Type} (cores : Nat) (pending : List α) (job : α) :
    (enqueue cores pending job).1 = none ↔
      pending.length + 1 < Api.ArbIdealTasks.capacity cores := by
  unfold enqueue
  dsimp only
  split
  · simpa using ‹(pending ++ [job]).length < _›
  · rename_i full
    simp only [List.length_append, List.length_cons, List.length_nil] at full
    cases pending <;> simp_all

theorem enqueue_bounds {α : Type} (cores : Nat) (pending : List α) (job : α)
    (room : pending.length < Api.ArbIdealTasks.capacity cores) :
    (enqueue cores pending job).2.length < Api.ArbIdealTasks.capacity cores ∧
      (enqueue cores pending job).2.length + (enqueue cores pending job).1.toList.length =
        pending.length + 1 := by
  constructor
  · unfold enqueue
    dsimp only
    split
    · assumption
    · simpa using room
  · have preserved := congrArg List.length (enqueue_order cores pending job)
    simpa [Nat.add_comm] using preserved

theorem enqueue_serial {α : Type} (cores : Nat) (single : cores ≤ 2) (job : α) :
    enqueue cores [] job = (some job, []) := by
  have one : Api.ArbIdealTasks.capacity cores = 1 := by unfold Api.ArbIdealTasks.capacity; omega
  simp [enqueue, one]

theorem cold_only (cfg : Config.Layers) (q : Candidate.Request) (j : Journal)
    (wait : waiting cfg q j = true) :
    SourcePolicy.check cfg q.spec q.root = none ∧ action cfg (pinned q) j = .load := by
  unfold waiting at wait
  dsimp only at wait
  cases h : SourcePolicy.check cfg q.spec q.root <;>
    cases a : action cfg (pinned q) j <;> simp_all

/-- Taking the HTTP snapshot is only considered after checking the original
    request and after the pinned request misses the manifest cache. -/
theorem pendingURL_load (cfg : Config.Layers) (q : Candidate.Request) (j : Journal)
    (url : String) (active : pendingURL cfg j q = some url) :
    SourcePolicy.check cfg q.spec q.root = none ∧ action cfg (pinned q) j = .load := by
  apply cold_only
  cases h : waiting cfg q j
  · simp [pendingURL, guard, failure, h] at active
  · rfl

theorem pendingURL_registry (cfg : Config.Layers) (q : Candidate.Request) (j : Journal)
    (target : Package.Spec.Request) (constraint : Package.Spec.Constraint)
    (reg : (pinned q).spec.registryTarget? = some (target, constraint)) :
    pendingURL cfg j q = some (HttpClient.packumentRequest cfg target (pinned q).full).url ↔
      waiting cfg q j = true ∧
      (pinned q).hint.any (fun h => h.integrity.any fun sri => (Integrity.parse sri).isEmpty) = false := by
  cases w : waiting cfg q j <;>
    cases i : (pinned q).hint.any (fun h => h.integrity.any fun sri => (Integrity.parse sri).isEmpty) <;>
    simp [pendingURL, w, guard, failure, reg, i]

theorem registry_wait_iff (cfg : Config.Layers) (q : Candidate.Request) (j : Journal)
    (target : Package.Spec.Request) (constraint : Package.Spec.Constraint)
    (ok : SourcePolicy.check cfg q.spec q.root = none) (load : action cfg (pinned q) j = .load)
    (reg : (pinned q).spec.registryTarget? = some (target, constraint))
    (full : (pinned q).full = true) :
    waiting cfg q j = true ↔ j.documents[documentKey cfg target true]? = none := by
  simp [waiting, ok, load, reg, full, Std.HashMap.contains_eq_isSome_getElem?, -Std.HashMap.isSome_getElem?_eq_contains]

theorem refused_no_slot (cfg : Config.Layers) (q : Candidate.Request) (j : Journal)
    (denial : SourcePolicy.Denial) (denied : SourcePolicy.check cfg q.spec q.root = some denial) :
    waiting cfg q j = false := by
  simp [waiting, denied]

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
