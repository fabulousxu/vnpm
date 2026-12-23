import Vnpm.Api.ArbQueryNotices
import Vnpm.Api.ArbQueryPlan
import Vnpm.Proofs.ApiArbNodeFlags

namespace Vnpm.Api.ArbQueryNotices
open ArbDecision Graph.Query

theorem submit_iff (read : String → Bool) :
    follow read (rules.get "send") =
      .bool (read "dependency" && read "public" && read "new") := by
  change follow read (submit.encode id Json.bool) = _
  simp [submit,ArbNodeFlags.wire_any,Bool.and_assoc]

theorem root_first (read : String → Bool) (root : read "dependency" = false) :
    submit.trace read = ["dependency"] := by
  simp [submit,anyOf,alternatives,requireAll,Tree.trace,root]

theorem private_stop (read : String → Bool)
    (dep : read "dependency" = true) (hidden : read "public" = false) :
    submit.trace read = ["dependency","public"] := by
  simp [submit,anyOf,alternatives,requireAll,Tree.trace,dep,hidden]

theorem selectors (cs : List Condition) :
    plan (.arr [.str "compile",ArbQueryPlan.conditions cs]) =
      .ok (.arr (cs.map fun c => clause c.severities.reverse c.cwes.reverse)) := by
  have rows (xs : List String) : (xs.map Json.str).mapM Json.string? = some xs := by
    induction xs with
    | nil => rfl
    | cons x xs ih => simp [List.mapM_cons,Json.string?,ih]
  have all (ys : List Condition) :
      (ys.map fun c => Json.arr [.arr (c.severities.reverse.map Json.str),
        .arr (c.cwes.reverse.map Json.str)]).mapM compile =
      .ok (ys.map fun c => clause c.severities.reverse c.cwes.reverse) := by
    induction ys with
    | nil => rfl
    | cons c cs ih => simp only [List.map_cons,List.mapM_cons,compile,rows,ih,bind,Except.bind,pure,Except.pure]
  simp only [plan,ArbQueryPlan.conditions,all,bind,Except.bind,pure,Except.pure]

theorem unbounded (ks : List String) :
    levels ks = .null ↔ ks = [] ∨ "*" ∈ ks := by
  by_cases h : ks = [] <;> simp [levels,h]

theorem restricted (ks : List String) (nonempty : ks ≠ []) (bound : "*" ∉ ks) (s : String) :
    Json.str s ∈ (levels ks).items ↔ s ∈ ks := by
  simp [levels,nonempty,bound,Json.items]

theorem presence (ks : List String) :
    categories ks = .str "length" ↔ "*" ∈ ks := by
  simp [categories]

theorem category_iff (ks : List String) (explicit : "*" ∉ ks) (s : String) :
    Json.str s ∈ (categories ks).items ↔ ∃ k ∈ ks, "CWE-" ++ k = s := by
  simp [categories,explicit,Json.items]

theorem invalid_first (k a b v : String) (e : Error) (h : interval k a = .error e) :
    applies k a b v = .error e := by simp [applies,h,bind,Except.bind]

theorem intersects (a v : String) (first current : SemVer.Range)
    (ha : Vulnerable.parseRange a = .ok first) (hv : Vulnerable.parseRange v = .ok current) :
    applies "string" a "string" v = .ok (.bool (first.intersects current)) := by
  simp [applies,interval,ha,hv,Except.mapError,bind,Except.bind,pure,Except.pure]

end Vnpm.Api.ArbQueryNotices
