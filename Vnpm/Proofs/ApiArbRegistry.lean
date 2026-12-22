import Vnpm.Api.ArbRegistry
import Vnpm.Proofs.RegistrySource

namespace Vnpm.Api.ArbRegistry
open Install.RegistrySource Registry.Address

theorem anonymous_web (u : Location) (regs : List Location) (yes : allowed u regs = true) :
    u.userinfo = false ∧ (u.url.scheme = "http" ∨ u.url.scheme = "https") ∧
    u.url.host ≠ "" ∧ u.url.path.startsWith "/" = true := by
  simp only [allowed,Bool.and_eq_true] at yes
  simpa [eligible,and_assoc] using yes.1.1

theorem every_registry (u r : Location) (regs : List Location)
    (yes : allowed u regs = true) (member : r ∈ regs) : eligible r = true := by
  simp only [allowed,Bool.and_eq_true] at yes
  exact List.all_eq_true.mp yes.1.2 r member

theorem no_empty_registries (u : Location) : allowed u [] = false := by
  simp [allowed,mediated]

theorem covered_origin (u r : Location) (rest : List Location)
    (yes : allowed u (r :: rest) = true) :
    r.url.scheme = u.url.scheme ∧ r.url.host = u.url.host ∧
      u.url.path.startsWith (directory r.url) := by
  simp only [allowed,Bool.and_eq_true] at yes
  exact origin_and_path r.url u.url (rest.map Location.url) yes.2

theorem all_agree (u first other : Location) (rest : List Location)
    (yes : allowed u (first :: rest) = true) (member : other ∈ rest) :
    sameOrigin first.url other.url = true ∧ directory first.url = directory other.url := by
  simp only [allowed,Bool.and_eq_true] at yes
  exact no_mixed_registries first.url u.url other.url (rest.map Location.url)
    yes.2 (List.mem_map.mpr ⟨other,member,rfl⟩)

theorem credential_guard (u r : Location) (rule : String) (source : Option URL)
    (secret : u.userinfo = true) (target : URL) (change : rewrite? u.url r.url rule source = some target)
    (cross : sameOrigin u.url target = false) : replacement u r rule source = .null := by
  simp [replacement,change,secret,cross]

theorem rewrite_target (u r : URL) (rule : String) (source : Option URL)
    (target : URL) (change : rewrite? u r rule source = some target) :
    target.scheme = r.scheme ∧ target.host = r.host ∧ target.query = u.query := by
  simp only [rewrite?,bind,pure,Option.bind_eq_some_iff,Option.some.injEq] at change
  obtain ⟨_, _, _, _, rfl⟩ := change
  exact ⟨rfl,rfl,rfl⟩

theorem port_mismatch (u r source : URL) (rule : String)
    (conditional : rule ≠ "always") (host : source.host ≠ u.host) :
    rewrite? u r rule (some source) = none := by
  simp [rewrite?,guard,host,conditional]

theorem path_mismatch (u r source : URL) (rule : String)
    (base : (strip source.path).isEmpty = false)
    (wrong : prefixPath u.path (strip source.path) = false) :
    rewrite? u r rule (some source) = none := by
  simp [rewrite?,guard,base,wrong]

theorem credential_cross_origin (u r : Location) (rule : String) (source : Option URL)
    (secret : u.userinfo = true) (cross : sameOrigin u.url r.url = false) :
    ∀ path, replacement u r rule source ≠ .str path := by
  intro path
  cases h : rewrite? u.url r.url rule source with
  | none => simp [replacement,h]
  | some target =>
    obtain ⟨scheme,host,_⟩ := rewrite_target _ _ _ _ _ h
    have different : sameOrigin u.url target = false := by
      simpa [sameOrigin,scheme,host] using cross
    rw [credential_guard _ _ _ _ secret _ h different]
    simp

end Vnpm.Api.ArbRegistry
