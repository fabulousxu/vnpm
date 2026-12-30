import Vnpm.Api.ArbYarn
import Vnpm.Proofs.YarnReader
import Vnpm.Proofs.ApiArbEdge

namespace Vnpm.Api.ArbYarn
open Lockfile.Yarn

theorem split_plan (chunks : List String) :
    plan (.arr [.str "split",strings chunks]) = .ok (strings (splitChunks chunks)) := by
  have h : (chunks.map Json.str).mapM text = .ok chunks := by
    induction chunks with
    | nil => rfl
    | cons x xs ih => simp [List.mapM_cons,ih,text,bind,Except.bind,pure,Except.pure]
  simp [plan,strings,h,bind,Except.bind,pure,Except.pure]

theorem wire_failure (src : SyntaxError) :
    event ⟨.invalid,src⟩ =
      .arr [.str "invalid",.null,.null,.num src.position,.num src.line,.str src.content] ∧
      ∀ s rest, (Reader.consume s (⟨.invalid,src⟩ :: rest)).error = some src := by
  exact ⟨rfl,fun s rest => (stop_at_failure s _ rest (invalid_row s)).1⟩

theorem section_preserves_value (key value : String) :
    assignment true [key,value] = [key,value] := rfl

theorem assignment_matches (e : Entry) (sub : Option String) (body k v : String)
    (parts : split body false = [k,v]) :
    ∃ val, assignment false [k,v] = [k,val] ∧
      update e sub (.assignment false body) = some ({e with data := e.data.set k (.str val)},sub) := by
  exact ⟨scalar k v,rfl,by simp [update,parts]⟩

theorem alias_visibility (t : Table) (i : Nat) (specs : List String) :
    (t.extend i specs false).index = t.index := by
  unfold Table.extend
  split <;> rfl

theorem register_alias (t : Table) (i : Nat) (specs : List String) (k : String) (e : Entry)
    (existsAt : t.groups[i]? = some e) (member : k ∈ specs) :
    (t.extend i specs true).index[k]? = some i := by
  simp [Table.extend,existsAt,index_fold,member]

theorem conflict_ignored {α : Type} (prior : Option α) (found : α) :
    route prior (some (found,false)) = .skip := by cases prior <;> rfl

theorem wire_merge {α : Type} (prior : Option α) (other : Option (α × Bool)) :
    let part := if prior.isSome then "matched" else "initial"
    let key := match other with
      | none => "new"
      | some (_,true) => "same"
      | some (_,false) => "different"
    ((rules.get part).get key) = .str (action (route prior other)) := by
  cases other with
  | none => cases prior <;> rfl
  | some p => obtain ⟨_,v⟩ := p; cases v <;> cases prior <;> rfl

theorem version_fallback (a b : Json) (noDigest : agree a b "integrity" = none)
    (noSource : agree a b "resolved" = none) :
    compatible a b = (agree a b "version").getD true := by
  cases h : agree a b "version" <;> simp [compatible,compareFields,noDigest,noSource,h]

theorem empty_group (key : String) :
    field (.arr [.str key,.arr []]) = .ok (fieldText key (.obj [])) := by rfl

theorem nested_scalar (key value : String) :
    member (.arr [.str key,.str value]) = .ok ("    " ++ quote key ++ " " ++ quote value) := by rfl

theorem malformed_group (key : String) (items : List Json) :
    field (.arr [.str key,.arr (.null :: items)]) = .error invalid := by
  simp [field,List.mapM_cons,member,bind,Except.bind]

open ArbDecision

/-- Plain data access. A live object can instead supply its own observations
    (including identity comparison); the wire and trace statements don't
    require getters to be pure. -/
def fieldsOf (a b : Json) : Check → Bool
  | .found => true
  | .prior k => ((a.get? k).filter Package.Update.truthy).isSome
  | .incoming k => ((b.get? k).filter Package.Update.truthy).isSome
  | .equal k => a.get k == b.get k

theorem compare_correct (a b : Json) (keys : List String) :
    (comparePlan keys).run (fieldsOf a b) =
      if (keys.findSome? (agree a b)).getD true then "same" else "different" := by
  induction keys with
  | nil => rfl
  | cons k ks ih =>
    cases x : a.get? k with
    | none => simp [comparePlan,Tree.run,fieldsOf,agree,x,ih]
    | some l =>
      cases y : b.get? k with
      | none => simp [comparePlan,Tree.run,fieldsOf,agree,x,y,ih]
      | some r =>
        cases hl : Package.Update.truthy l <;> cases hr : Package.Update.truthy r <;>
          simp [comparePlan,Tree.run,fieldsOf,agree,Json.get,Option.filter,List.findSome?,x,y,hl,hr,ih]

theorem wire_lookup (read : String → Bool) :
    follow read (rules.get "lookup") = .str (lookup.run (read ∘ Check.key)) :=
  ArbEdge.follow_correct lookup Check.key Json.str read (by intro; rfl)

theorem lookup_missing (read : Check → Bool) (h : read .found = false) :
    lookup.run read = "new" ∧ lookup.trace read = [.found] := by
  simp [lookup,Tree.run,Tree.trace,h]

theorem lookup_first (read : Check → Bool) (k : String) (ks : List String)
    (ha : read (.prior k)) (hb : read (.incoming k)) :
    (comparePlan (k :: ks)).trace read = [.prior k,.incoming k,.equal k] ∧
    (comparePlan (k :: ks)).run read = if read (.equal k) then "same" else "different" := by
  cases h : read (.equal k) <;> simp [comparePlan,Tree.trace,Tree.run,ha,hb,h]

theorem existing_entry {α : Type} (prior : Option α) (entry : α) (a b : Json) :
    let part := if prior.isSome then "matched" else "initial"
    (rules.get part).get (lookup.run (fieldsOf a b)) =
      .str (action (route prior (some (entry,compatible a b)))) := by
  have selected : lookup.run (fieldsOf a b) =
      if compatible a b then "same" else "different" := compare_correct a b compareFields
  simp only [selected]
  rw [← wire_merge]
  cases compatible a b <;> rfl

theorem projection_mem (opts : Graph.Options) (n : Graph.Node) (k : String) (v : Json) :
    (k, v) ∈ (nodeData opts n).fields ↔ ∃ s ∈ sources, s.name = k ∧ s.value opts n = some v := by
  simp [nodeData,Json.fields,List.mem_filterMap,Option.map_eq_some_iff]
  grind

theorem projected_resolution (opts : Graph.Options) (n : Graph.Node) (v : Json) :
    ("resolved",v) ∈ (nodeData opts n).fields ↔
      n.resolved.isEmpty = false ∧ v = .str (Lockfile.relativeResolution opts n) := by
  rw [projection_mem]
  cases h : n.resolved.isEmpty <;> simp [sources, Source.name, Source.value,h] <;> exact eq_comm

theorem wire_sources :
    rules.get "sources" = .arr [
      strings ["package","dependencies"], strings ["package","optionalDependencies"],
      strings ["node","version"], strings ["relative","resolved"], strings ["node","integrity"]] := rfl

end Vnpm.Api.ArbYarn
