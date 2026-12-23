import Vnpm.Api.ArbBinCheck
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.ApiArbNodeBins

namespace Vnpm.Api.ArbBinCheck
open ArbDecision

theorem global_required (read : String → Bool) :
    follow read (rules.get "required") =
      .bool (read "top" && read "normal") := by
  change follow read (required.encode id Json.bool) = _
  simp [required,ArbNodeFlags.wire_any]

theorem within_package (read : String → Bool) :
    follow read (rules.get "owned") =
      .bool (read "same" || read "under") := by
  change follow read (owned.encode id Json.bool) = _
  simp [owned,ArbNodeFlags.wire_any]

theorem local_short (read : String → Bool) (h : read "top" = false) :
    required.trace read = ["top"] ∧ follow read (rules.get "required") = .bool false := by
  simp [required,anyOf,alternatives,requireAll,Tree.trace,h,global_required]

theorem conflict (read : String → Bool) :
    follow read (rules.get "owned") = .bool false ↔ read "same" = false ∧ read "under" = false := by
  simp [within_package]

theorem item_iff (name path : String) (x : String × Json) :
    item (name,path) = some x ↔ (ArbNodeBins.key name ≠ "" ∧ ArbNodeBins.key name ≠ "." ∧
      ArbNodeBins.key name ≠ ".." ∧ target path ≠ "") ∧ x = (ArbNodeBins.key name,.str (target path)) := by
  unfold item
  cases h : (ArbNodeBins.key name != "" && ArbNodeBins.key name != "." &&
      ArbNodeBins.key name != ".." && !(target path).isEmpty) <;>
    simp [h,guard] <;> simp [Bool.and_eq_true,and_assoc] at h
  · constructor
    · exact nofun
    · rintro ⟨⟨a,b,c,d⟩,_⟩
      exact False.elim (d (h a b c))
  · exact ⟨fun hx => ⟨h,hx.symm⟩,fun hx => hx.2.symm⟩

theorem visible_item (pairs : List (String × String)) (key : String) (body : Json)
    (member : (key,body) ∈ (pairs.filterMap item).filter (fun v => v.1 != "__proto__")) :
    ArbNodeBins.permitted key ∧ ∃ pair ∈ pairs, key = ArbNodeBins.key pair.1 ∧
      body = .str (target pair.2) ∧ target pair.2 ≠ "" := by
  obtain ⟨m,ok⟩ := List.mem_filter.mp member
  obtain ⟨⟨name,path⟩,present,e⟩ := List.mem_filterMap.mp m
  obtain ⟨⟨a,b,c,d⟩,shape⟩ := (item_iff name path _).mp e
  cases shape
  exact ⟨(ArbNodeBins.accept_key _).mpr ⟨a,b,c,bne_iff_ne.mp ok⟩,
    (name,path),present,rfl,rfl,d⟩

theorem delete_iff (pairs : List (String × String)) :
    clean pairs = .null ↔ ∀ pair ∈ pairs, item pair = none := by
  unfold clean
  simp [Json.object]

theorem malformed (rest : List Json) :
    plan (.arr [.str "clean",.arr (.null :: rest)]) = .error invalid := by rfl

end Vnpm.Api.ArbBinCheck
