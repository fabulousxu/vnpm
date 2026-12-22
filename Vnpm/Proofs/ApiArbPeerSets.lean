import Vnpm.Api.ArbPeerSets
import Vnpm.Proofs.ApiArbOptional

namespace Vnpm.Api.ArbPeerSets
open Graph Resolver Resolver.PeerGroup

theorem invalid_ignored (isPeer : Bool) :
    route false isPeer = route false false ∧ follow false isPeer = false ∧
      entry false isPeer = .skip := by
  simp [route,follow,entry]

theorem follow_iff (e : Edge) :
    peer e = true ↔ e.problem = none ∧ e.kind.isPeer = true := by
  simp [peer,follow]

theorem entry_iff (valid isPeer top : Bool) :
    (entry valid isPeer).accepts top = true ↔
      valid = true ∧ (isPeer = false ∨ top = true) := by
  cases valid <;> cases isPeer <;> simp [entry, Entry.accepts]

theorem source_condition (t : Tree) (e : Edge) :
    enters t e = true ↔ e.problem = none ∧ (e.kind.isPeer = false ∨
      ∃ owner, t.node? e.src = some owner ∧ owner.isTop = true) := by
  cases h : t.node? e.src <;> simp [enters,entry_iff,h]

theorem chosen_iff (id : Nat) (ids : List Nat) : choose id ids = true ↔ id ∈ ids := by
  simp [choose,relevant]

theorem missing_focus (ids : List Nat) (ok : ArbGather.increasing 0 ids = true) :
    choose 0 ids = false := by
  have lower (xs : List Nat) (bound : Nat) (inc : ArbGather.increasing bound xs = true) :
      ∀ n ∈ xs, bound < n := by
    induction xs generalizing bound with
    | nil => simp
    | cons x rest ih =>
      simp only [ArbGather.increasing, Bool.and_eq_true, decide_eq_true_eq] at inc
      intro n hn
      rcases List.mem_cons.mp hn with rfl|h
      · exact inc.1
      · exact Nat.lt_trans inc.1 (ih x inc.2 _ h)
  cases h : choose 0 ids with
  | false => rfl
  | true => exact (Nat.lt_irrefl 0 (lower ids 0 ok _ ((chosen_iff _ _).mp h))).elim

theorem focus_in_union (t : Tree) (focus : String) (group : Locations)
    (ok : peerUnion t focus = .ok group) : focus ∈ group := by
  unfold peerUnion at ok
  exact ArbOptional.keeps_visited _ _ _ _ ok _ ((ArbOptional.queue_push _ _ _).mpr (.inr rfl))

theorem entry_origin (t : Tree) (focus target : String) (out : List PeerEntry)
    (ok : peerEntriesAt t focus target = .ok out) (p : PeerEntry) (mem : p ∈ out) :
    p.edge ∈ t.edgesIn target ∧ enters t p.edge = true ∧
    dependencySet t [target] peer = .ok p.members ∧ focus ∈ p.members ∧ target ∈ p.members := by
  unfold peerEntriesAt at ok
  dsimp only at ok
  split at ok
  · simp [pure, Except.pure] at ok
    subst out; contradiction
  cases h : dependencySet t [target] peer with
  | error e => simp [h,bind,Except.bind] at ok
  | ok group =>
    simp only [h,bind,Except.bind] at ok
    split at ok
    · simp [pure, Except.pure] at ok
      subst out; contradiction
    · rename_i yes
      simp [pure, Except.pure] at ok
      subst out
      obtain ⟨e,input,rfl⟩ := List.mem_map.mp mem
      have both := List.mem_filter.mp input
      have inside : focus ∈ group := by simpa [relevant] using yes
      exact ⟨both.1,both.2,rfl,inside,ArbOptional.discovered_roots _ _ _ _ h _ (by simp)⟩

theorem entry_complete (t : Tree) (focus target : String) (out : List PeerEntry)
    (ok : peerEntriesAt t focus target = .ok out) (e : Edge) (incoming : e ∈ t.edgesIn target)
    (accept : enters t e = true) (group : Locations)
    (reached : dependencySet t [target] peer = .ok group) (contains : focus ∈ group) :
    PeerEntry.mk e group ∈ out := by
  have input := List.mem_filter.mpr (And.intro incoming accept)
  have nonempty : (t.edgesIn target).filter (enters t) ≠ [] := List.ne_nil_of_mem input
  simp [peerEntriesAt,nonempty,reached,bind,Except.bind,relevant,contains,pure,Except.pure] at ok
  subst out
  exact List.mem_map.mpr ⟨e,input,rfl⟩

end Vnpm.Api.ArbPeerSets
