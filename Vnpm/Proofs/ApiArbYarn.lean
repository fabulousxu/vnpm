import Vnpm.Api.ArbYarn
import Vnpm.Proofs.YarnReader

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

end Vnpm.Api.ArbYarn
