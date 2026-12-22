import Vnpm.Api.ArbIdentity

namespace Vnpm.Api.ArbIdentity
open Install.RegistrySource

theorem field_raw (bundled conditional valid : Bool) :
    field bundled conditional valid = "rawSpec" ↔
      bundled = true ∨ (conditional = true ∧ valid = false) := by
  cases bundled <;> simp [field,useRaw]

theorem bundle_wins (conditional valid : Bool) :
    plan (.arr [.str "field",.bool true,.bool conditional,.bool valid]) =
      .ok (.str "rawSpec") := by
  simp [plan,field,useRaw]

theorem peer_alias (name : String) (root : Bool) :
    (makeClaim name root true true).peer = false := by
  rfl

theorem preferred_member (claims : List Claim) (c : Claim)
    (member : c ∈ preferred claims) : c ∈ claims := by
  unfold preferred at member
  dsimp at member
  split at member
  · exact (List.mem_filter.mp (List.mem_filter.mp member).1).1
  · split at member
    · exact (List.mem_filter.mp member).1
    · exact member

theorem name_iff (claims : List Claim) (name : String) :
    name ∈ names claims ↔ ∃ c ∈ claims, c.name = name ∧
      (c ∈ preferred claims ∨ c.alias = true) := by
  simp only [names,List.mem_eraseDups,List.mem_map,List.mem_append,List.mem_filter]
  constructor
  · rintro ⟨c,h,eq⟩
    rcases h with hp|⟨member,ha⟩
    · exact ⟨c, preferred_member _ _ hp,eq,.inl hp⟩
    · exact ⟨c,member,eq,.inr ha⟩
  · rintro ⟨c,member,eq,h⟩
    exact ⟨c,h.imp_right (fun ha => ⟨member,ha⟩),eq⟩

theorem all_aliases (claims : List Claim) (c : Claim)
    (member : c ∈ claims) (alias : c.alias = true) : c.name ∈ names claims :=
  (name_iff _ _).mpr ⟨c,member,rfl,.inr alias⟩

theorem preferred_roots (claims : List Claim) (c : Claim)
    (member : c ∈ claims) (root : c.root = true) (normal : c.peer = false) :
    preferred claims = (claims.filter (!·.peer)).filter (·.root) := by
  have has : c ∈ (claims.filter (!·.peer)).filter (·.root) := by simp [member,normal,root]
  have nonempty : ((claims.filter (!·.peer)).filter (·.root)).isEmpty = false := by
    exact List.isEmpty_eq_false_iff.mpr (List.ne_nil_of_mem has)
  simp only [preferred,nonempty,Bool.not_false,ite_true]

theorem regular_root (claims : List Claim) (c : Claim)
    (member : c ∈ claims) (root : c.root = true) (normal : c.peer = false) :
    c ∈ preferred claims := by
  rw [preferred_roots _ _ member root normal]
  simp [member,normal,root]

theorem root_precedence (claims : List Claim) (c : Claim)
    (member : c ∈ claims) (root : c.root = true) (normal : c.peer = false)
    (name : String) (chosen : name ∈ names claims) :
    ∃ d ∈ claims, d.name = name ∧ ((d.root = true ∧ d.peer = false) ∨ d.alias = true) := by
  obtain ⟨d, hd, equal, hs⟩ := (name_iff _ _).mp chosen
  refine ⟨d,hd,equal,?_⟩
  rcases hs with h|h
  · rw [preferred_roots _ _ member root normal] at h
    obtain ⟨regular, selected⟩ := List.mem_filter.mp h
    exact .inl ⟨selected,by simpa using (List.mem_filter.mp regular).2⟩
  · exact .inr h

theorem no_identity : plan (.arr [.str "names",.arr []]) = .ok .null := by
  rfl

theorem empty_name (root peer alias : Bool) :
    decodeClaim (.arr [.str "",.bool root,.bool peer,.bool alias]) = .error invalid := by
  rfl

end Vnpm.Api.ArbIdentity
