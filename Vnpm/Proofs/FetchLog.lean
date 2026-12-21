import Vnpm.Registry.FetchLog
import Vnpm.Resolver.Ideal

namespace Vnpm.Registry.FetchLog

open Http

theorem hit_iff (req : Request) (r : Response) (prior fresh : Bool) :
    cacheState req r prior fresh = .hit ↔
      req.cache = true ∧ r.cached = true ∧ fresh = true := by
  cases hc : req.cache <;> cases hr : r.cached <;> cases fresh <;> cases prior <;>
    cases hs : ResponseCache.storable req r <;> simp [cacheState, hc, hr, hs]

theorem storing_iff (req : Request) (r : Response) (prior fresh : Bool) :
    (cacheState req r prior fresh = .miss ∨ cacheState req r prior fresh = .updated) ↔
      ResponseCache.storable req r = true := by
  cases hc : req.cache <;> cases hr : r.cached <;> cases prior <;> cases fresh <;>
    cases hs : ResponseCache.storable req r <;> simp [cacheState, hc, hr, hs] <;>
    simp [ResponseCache.storable, hc, hr] at hs

theorem network_only (req : Request) (r : Response) (prior fresh : Bool)
    (uncached : req.cache = false) : cacheState req r prior fresh = .none := by
  simp [cacheState, uncached]

theorem cached_notice (verb : String) (r : Response) (elapsed : Nat) (s : CacheState)
    (cached : r.cached = true) :
    complete verb r elapsed s = [.http (line verb r elapsed s)] := by
  simp [complete, cached]

theorem response_independent (verb : String) (r : Response) (elapsed : Nat) (s : CacheState)
    (body : ByteArray) (reason : String) (headers : Headers)
    (same : headers.lookup "npm-notice" = r.headers.lookup "npm-notice") :
    complete verb {r with headers, body, reason} elapsed s = complete verb r elapsed s := by
  simp [complete, same, line]

theorem transfer_last (verb : String) (r : Response) (elapsed : Nat) (s : CacheState) :
    (complete verb r elapsed s).getLast? = some (.http (line verb r elapsed s)) := by
  simp [complete]

theorem hit_line (verb : String) (r : Response) (elapsed : Nat)
    (single : r.attempts ≤ 1) :
    line verb r elapsed .hit = "cache " ++ Config.redact r.url ++
      " " ++ toString elapsed ++ "ms (cache hit)" := by
  simp [line, Nat.not_lt.mpr single, CacheState.suffix, String.append_assoc]

end Vnpm.Registry.FetchLog

namespace Vnpm.Resolver.Ideal

theorem placement_iff (tree : Graph.Tree) (p : Place.Placement) :
    (placement tree p).isSome = true ↔ p.selected.isSome = true := by
  simp [placement]

theorem placement_source {tree : Graph.Tree} {p : Place.Placement} {item : Progress.Placement}
    (reported : placement tree p = some item) :
    item.source = owner tree p.edge.src ∧ item.want = p.edge.spec ∧ item.name = p.dep.name ∧
    item.version = p.dep.version ∧ ∃ trial, p.selected = some trial ∧
      trial.decision.target = item.target ∧ trial.decision.result.label = item.decision := by
  simp [placement] at reported
  obtain ⟨trial, h, rfl⟩ := reported
  exact ⟨rfl,rfl,rfl,rfl,trial,h,rfl,rfl⟩

end Vnpm.Resolver.Ideal
