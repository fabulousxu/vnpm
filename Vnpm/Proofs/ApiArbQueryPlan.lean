import Vnpm.Api.ArbQueryPlan
import Vnpm.Proofs.ApiArbNodeFlags
import Vnpm.Proofs.Selector

namespace Vnpm.Api.ArbQueryPlan
open ArbDecision Graph.Query

theorem link_guard (read : String → Bool) :
    follow read (rules.get "link") =
      .bool (read "link" || (read "top" && read "nested")) := by
  change follow read (link.encode id Json.bool) = _
  simp [link,ArbNodeFlags.wire_any]

theorem parent_guard (read : String → Bool) :
    follow read (rules.get "direct") =
      .bool (read "top" && read "parent") := by
  change follow read (direct.encode id Json.bool) = _
  simp [direct,ArbNodeFlags.wire_any]

theorem linked_child (read : String → Bool) :
    follow read (rules.get "fromLink") =
      .bool (read "parent" && read "outside") := by
  change follow read (fromLink.encode id Json.bool) = _
  simp [fromLink,ArbNodeFlags.wire_any]

theorem propagate (read : String → Bool) :
    follow read (rules.get "inherited") =
      .bool (read "kind" || read "flag" || read "up") := by
  change follow read (inherited.encode id Json.bool) = _
  simp [inherited,ArbNodeFlags.wire_any,Bool.or_assoc]

theorem match_name (read : String → Bool) :
    follow read (rules.get "id") = .bool (read "folder" || read "declared") := by
  change follow read (matchId.encode id Json.bool) = _
  simp [matchId,ArbNodeFlags.wire_any]

theorem parsed_type (read : String → Bool) :
    follow read (rules.get "edgeType") = .bool (if read "registry" then read "listed"
      else read "equal") := by
  change follow read (edgeType.encode id Json.bool) = _
  rw [ArbEdge.follow_correct _ _ _ _ (by intro; rfl)]
  cases r : read "registry" <;> simp [edgeType,Tree.run,r,ArbNodeFlags.anyOf_run]

theorem flag_field (a b : NodeFlag) :
    (a.path.1 = b.path.1 ∧ a.path.2.map Json.str = b.path.2.map Json.str) ↔ a = b := by
  cases a <;> cases b <;> simp [NodeFlag.path]

theorem degree_field (a b : Degree) :
    (a.path.1 = b.path.1 ∧ a.path.2.map Json.str = b.path.2.map Json.str) ↔ a = b := by
  cases a <;> cases b <;> simp [Degree.path]

theorem field_unique (a b : NodeFilter) :
    fieldTest a = fieldTest b ↔ a = b := by
  cases a <;> cases b <;>
    simp [fieldTest,NodeFilter.path,flag_field,degree_field]
  all_goals
    intro _
    exact ⟨fun h => Int.ofNat.inj (congrArg Decimal.mantissa h),fun h => by rw [h]⟩

theorem source_unique (x y : Input) : source x = source y ↔ x = y := by
  cases x <;> cases y <;> decide

theorem op_child (op : String) : action op = "child" ↔ op = ">" := by
  unfold action
  split <;> simp_all
  repeat' split
  all_goals decide

theorem child_step (ctx : Context) (parents candidates result : List Subject) (op : String)
    (wire : action op = "child") (ok : combine ctx op parents candidates = .ok result) (x : Subject) :
    x ∈ result ↔ x ∈ candidates ∧ ∃ n, ctx.tree.node? x.location = some n ∧
      ∃ parent ∈ Graph.Query.parents ctx n, ∃ prev ∈ parents,
        ∃ p, ctx.tree.node? prev.location = some p ∧ p.target = parent := by
  have h := (op_child op).mp wire
  subst op
  exact child_iff ctx parents candidates result ok x

theorem wire_group_empty (nested : Groups → Result) (i : Nat) :
    group nested ([],i) = .ok (.arr [.str (if i = 0 then "initial" else "empty"),.arr []]) := by
  cases i <;> rfl

theorem simple_id (nested : Groups → Result) (name : String) (i : Nat) :
    step nested (("",.id name),i) = .ok (.arr [
      .str (if i = 0 then "initial" else "current"),.str "replace",.arr [.str "id",.str name]]) := by
  cases i <;> rfl

theorem subsequent_id (nested : Groups → Result) (op name : String) (i : Nat) (rel : op ≠ "") :
    step nested ((op,.id name),i) = .ok (.arr [
      .str "inventory",.str (action op),.arr [.str "id",.str name]]) := by
  simp [step,candidatesFor,rel,source,instruction,bind,Except.bind,pure,Except.pure]

theorem parse_failure (q : String) (e : Graph.Error) (bad : parse q = .error e) :
    plan (.str q) = .error (failure e) := by simp [plan,bad,Except.mapError,bind,Except.bind]

end Vnpm.Api.ArbQueryPlan
