import Vnpm.Api.ArbVirtualEdges
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbVirtualEdges
open ArbDecision

theorem check_lock (read : String → Bool) :
    follow read (rules.get "inspect") =
      .bool (read "onDisk" && read "modern") := by
  change follow read (inspect.encode id Json.bool) = _
  simp [inspect,ArbNodeFlags.wire_any]

theorem optional_peer (read : String → Bool) :
    follow read (rules.get "move") =
      .bool (read "optional" && read "defined") := by
  change follow read (move.encode id Json.bool) = _
  simp [move,ArbNodeFlags.wire_any]

theorem compare_fields (read : String → Bool) :
    follow read (rules.get "agree") =
      .bool (read "found" && read "sameKind" && read "sameSpec") := by
  change follow read (agree.encode id Json.bool) = _
  simp [agree,ArbNodeFlags.wire_any,Bool.and_assoc]

def observe (k : Graph.Kind) (s : String) (seen : Option (Graph.Kind × String)) : String → Bool
  | "found" => seen.isSome
  | "sameKind" => seen.any (·.1 == k)
  | "sameSpec" => seen.any (·.2 == s)
  | _ => false

theorem agreement_iff (k : Graph.Kind) (s : String) (seen : Option (Graph.Kind × String)) :
    follow (observe k s seen) (rules.get "agree") = .bool true ↔ seen = some (k,s) := by
  rw [compare_fields]
  cases seen with
  | none => simp [observe]
  | some p => simp [observe,Prod.ext_iff]

theorem memory_read (read : String → Bool) (h : read "onDisk" = false) :
    inspect.trace read = ["onDisk"] := by
  simp [inspect,anyOf,alternatives,requireAll,Tree.trace,h]

theorem required_peer (read : String → Bool) (h : read "optional" = false) :
    move.trace read = ["optional"] := by
  simp [move,anyOf,alternatives,requireAll,Tree.trace,h]

theorem missing_edge (read : String → Bool) (h : read "found" = false) :
    agree.trace read = ["found"] := by
  simp [agree,anyOf,alternatives,requireAll,Tree.trace,h]

theorem different_kind (read : String → Bool) (h : read "found") (m : read "sameKind" = false) :
    agree.trace read = ["found","sameKind"] := by
  simp [agree,anyOf,alternatives,requireAll,Tree.trace,h,m]

theorem complete_order (k : Graph.Kind) :
    Json.str k.label ∈ (rules.get "order").items := by
  change Json.str k.label ∈ kinds.map fun i => .str i.label
  exact List.mem_map.mpr ⟨k,by cases k <;> decide,rfl⟩

theorem distinct_categories : (rules.get "order").items.Nodup := by
  change (kinds.map fun i => Json.str i.label).Nodup
  simp [kinds,Graph.Kind.label]

theorem conflicting_kind {a b : Graph.Kind} {s t : String} {seen : Option (Graph.Kind × String)}
    (ha : follow (observe a s seen) (rules.get "agree") = .bool true)
    (hb : follow (observe b t seen) (rules.get "agree") = .bool true) :
    a = b ∧ s = t := by
  have h := ((agreement_iff _ _ _).mp ha).symm.trans ((agreement_iff _ _ _).mp hb)
  simpa using h

end Vnpm.Api.ArbVirtualEdges
