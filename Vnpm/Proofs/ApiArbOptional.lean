import Vnpm.Api.ArbOptional
import Vnpm.Proofs.ResolverRelations

namespace Vnpm.Api.ArbOptional

open Graph Resolver Resolver.Optional

theorem only_required (t : Tree) (loc src : String) :
    src ∈ parents t loc ↔ ∃ e ∈ t.edgesIn loc, e.kind.isOptional = false ∧ e.src = src := by
  simp [parents, ascend, and_assoc]

theorem source_veto (seed : Bool) :
    sourceRule seed = .null ↔ ∀ inert, active seed inert = false := by
  cases seed <;> simp [sourceRule,active,table]

theorem considered (seeds inert : Locations) (e : Edge) :
    consider seeds inert e = true ↔
      (∀ loc, e.dest = some loc → loc ∉ seeds) ∧ e.src ∉ inert := by
  cases h : e.dest <;> simp [consider, active, h]

theorem queue_push (q : Walk.Queue) (x id : String) :
    id ∈ (q.push x).visited ↔ id ∈ q.visited ∨ id = x := by
  unfold Walk.Queue.push
  split
  · rename_i seen
    have mem := Std.HashSet.contains_iff_mem.mp seen
    grind
  · simp
    grind

theorem queue_batch (q : Walk.Queue) (xs : List String) (id : String) :
    id ∈ (xs.foldl Walk.Queue.push q).visited ↔ id ∈ q.visited ∨ id ∈ xs := by
  induction xs generalizing q with
  | nil => simp
  | cons x rest ih => simp [ih, queue_push, or_assoc]

theorem keeps_visited (next : String → List String) (q : Walk.Queue) (fuel : Nat)
    (group : Locations) (ok : Walk.reachableFrom next q fuel = .ok group) :
    ∀ loc ∈ q.visited, loc ∈ group := by
  induction fuel generalizing q with
  | zero =>
    rw [Walk.reachableFrom] at ok
    split at ok
    · exact Except.ok.inj ok ▸ fun _ h => h
    · contradiction
  | succ fuel ih =>
    obtain ⟨pending,visited⟩ := q
    cases pending with
    | nil =>
      simp [Walk.reachableFrom, pure, Except.pure] at ok
      exact ok ▸ fun _ h => h
    | cons loc rest =>
      rw [Walk.reachableFrom] at ok
      intro item mem
      apply ih _ ok item
      exact (queue_batch _ _ _).mpr (.inl mem)

theorem discovered_roots (t : Tree) (roots : List String) (keep : Edge → Bool) (group : Locations)
    (ok : dependencySet t roots keep = .ok group) (loc : String) (mem : loc ∈ roots) :
    loc ∈ group := by
  unfold dependencySet at ok
  exact keeps_visited _ _ _ _ ok loc ((queue_batch _ _ _).mpr (.inr mem))

theorem seed_protected (t : Tree) (seeds inert result : Locations) (loc : String)
    (mem : loc ∈ seeds)
    (indexed : ∀ e ∈ t.edgesIn loc, e.dest = some loc)
    (ok : gather t seeds.toList (consider seeds inert) = .ok result) : loc ∈ result := by
  cases h : dependencySet t seeds.toList (consider seeds inert) with
  | error e => simp [gather,h,bind,Except.bind] at ok
  | ok group =>
    simp only [gather,h,bind,Except.bind,pure,Except.pure,Except.ok.injEq] at ok
    subst result
    have sub : [loc] ⊆ group.toList := by
      intro p hp
      rw [List.mem_singleton.mp hp,Std.HashSet.mem_toList]
      exact discovered_roots _ _ _ _ h _ (Std.HashSet.mem_toList.mpr mem)
    have closed : ∀ p ∈ [loc], internal t (consider seeds inert) (.ofList [loc]) p = true := by
      intro p hp
      obtain rfl := List.mem_singleton.mp hp
      apply List.all_eq_true.mpr
      intro e he
      simp [consider,active,indexed e he,mem]
    have kept := pruned_maximal _ _ _ _ sub closed (List.mem_singleton_self loc)
    exact Std.HashSet.mem_ofList.mpr (List.contains_iff_mem.mpr kept)

theorem parent_seeds (t : Tree) (loc : String) (seeds : Locations)
    (ok : Walk.reachableFrom (parents t) (Walk.Queue.push {} loc) t.nodes.size = .ok seeds) :
    loc ∈ seeds ∧ ∀ e ∈ t.edgesIn loc, e.kind.isOptional = false → e.src ∈ seeds := by
  constructor
  · exact keeps_visited _ _ _ _ ok _ ((queue_push _ _ _).mpr (.inr rfl))
  · intro e mem required
    have parent : e.src ∈ parents t loc := (only_required t loc _).mpr ⟨e,mem,required,rfl⟩
    have init : Walk.Queue.push {} loc = ⟨[loc], ({} : Locations).insert loc⟩ := by
      simp [Walk.Queue.push]
    rw [init] at ok
    cases steps : t.nodes.size with
    | zero => simp [steps,Walk.reachableFrom] at ok
    | succ fuel =>
      rw [steps] at ok
      change Walk.reachableFrom (parents t)
        ((parents t loc).foldl Walk.Queue.push { visited := ({} : Locations).insert loc })
        fuel = .ok seeds at ok
      exact keeps_visited _ _ _ _ ok _ ((queue_batch _ _ _).mpr (.inr parent))

/-- For a graph whose incoming index records the actual destination,
    the initial failure and every direct required parent are in the
    removal set, even when they have further live incoming edges. -/
theorem failed_and_required (t : Tree) (inert out : Locations) (loc : String)
    (indexed : ∀ p, ∀ e ∈ t.edgesIn p, e.dest = some p)
    (ok : optionalSet t inert loc = .ok out) :
    loc ∈ out ∧ ∀ e ∈ t.edgesIn loc, e.kind.isOptional = false → e.src ∈ out := by
  cases h : Walk.reachableFrom (parents t) (Walk.Queue.push {} loc) t.nodes.size with
  | error e => simp [optionalSet,h,bind,Except.bind] at ok
  | ok seeds =>
    simp only [optionalSet,h,bind,Except.bind] at ok
    obtain ⟨start,up⟩ := parent_seeds t loc seeds h
    exact ⟨seed_protected _ _ _ _ _ start (indexed loc) ok,fun e he required =>
      seed_protected _ _ _ _ _ (up e he required) (indexed e.src) ok⟩

/-- Outside the seed region a shared dependency remains installed
    whenever a live user outside the removal set still needs it. -/
theorem shared_retained (t : Tree) (seeds inert out : Locations) (loc : String) (e : Edge)
    (ok : gather t seeds.toList (consider seeds inert) = .ok out)
    (incoming : e ∈ t.edgesIn loc) (dest : e.dest = some loc)
    (outside : loc ∉ seeds) (live : e.src ∉ inert) (user : e.src ∉ out) : loc ∉ out := by
  cases h : dependencySet t seeds.toList (consider seeds inert) with
  | error er => simp [gather,h,bind,Except.bind] at ok
  | ok group =>
    simp only [gather,h,bind,Except.bind,pure,Except.pure,Except.ok.injEq] at ok
    subst out
    intro removed
    have inside := pruned_internal t (consider seeds inert) group.toList loc
      (List.contains_iff_mem.mp (Std.HashSet.mem_ofList.mp removed))
    have check := List.all_eq_true.mp inside e incoming
    simp [consider,active,dest,outside,live] at check
    exact user (Std.HashSet.mem_ofList.mpr (List.contains_iff_mem.mpr check))

end Vnpm.Api.ArbOptional
