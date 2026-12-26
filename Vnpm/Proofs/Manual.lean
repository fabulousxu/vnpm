import Vnpm.Documentation.Manual
import Vnpm.Proofs.Collate
import Vnpm.Proofs.StringKeys

namespace Vnpm.Documentation

/-- Each documented option is either directly requested or named as
    mutually exclusive by a requested option. The reverse also holds. -/
theorem parameter_iff (options : List CLI.OptionDoc) (key : String) :
    key ∈ parameterKeys options ↔
      ∃ opt ∈ options, key = opt.key ∨ key ∈ opt.exclusive := by
  simp [parameterKeys, StringKeys.distinct_mem]

theorem parameter_unique (options : List CLI.OptionDoc) :
    (parameterKeys options).Nodup := StringKeys.distinct_nodup _

theorem config_all (ds : List Definition) : (configOrder ds).Perm ds := by
  unfold configOrder
  exact (List.filter_append_perm _ _).trans (Collate.sortBy_perm ds _)

theorem shorthands_all (xs : List (String × List String)) :
    (shorthandOrder xs).Perm xs :=
  (Collate.sortBy_perm _ _).trans (Collate.sortBy_perm _ _)

theorem insert_iff (path marker replacement source result : String) :
    insert path marker replacement source = .ok result ↔
      ∃ a b, source.splitOn marker = [a,b] ∧ result = a ++ replacement ++ b := by
  unfold insert
  cases source.splitOn marker with
  | nil => simp
  | cons a more =>
    cases more with
    | nil => simp
    | cons b more => cases more <;> simp [and_assoc,eq_comm]

theorem entry_ok {name : String} {src : Json} {out : String × Json}
    (ok : renderEntry (name,src) = .ok out) :
    ∃ text result, src = .str text ∧ render name text = .ok result ∧
      out = (name,.str result) := by
  cases src <;> try contradiction
  rename_i text
  cases h : render name text with
  | error e => simp [renderEntry,h,bind,Except.bind] at ok
  | ok result =>
    simp [renderEntry,h,bind,Except.bind,pure,Except.pure] at ok
    exact ⟨text,result,rfl,h,ok.symm⟩

private theorem entries_ok {files pages : Json.Fields}
    (ok : files.mapM renderEntry = .ok pages) :
    pages.map Prod.fst = files.map Prod.fst ∧
    ∀ (i : Nat) (name : String) (source : Json), files[i]? = some (name,source) →
      ∃ text result, source = .str text ∧ render name text = .ok result ∧
        pages[i]? = some (name,.str result) := by
  induction files generalizing pages with
  | nil =>
    simp [pure,Except.pure] at ok
    subst pages
    simp
  | cons pair files ih =>
    obtain ⟨key,body⟩ := pair
    cases h : renderEntry (key,body) with
    | error e => simp [List.mapM_cons,h,bind,Except.bind] at ok
    | ok value =>
      cases t : files.mapM renderEntry with
      | error e => simp [List.mapM_cons,h,t,bind,Except.bind] at ok
      | ok tail =>
        simp [List.mapM_cons,h,t,bind,Except.bind,pure,Except.pure] at ok
        subst pages
        obtain ⟨text,result,bodyEq,done,valueEq⟩ := entry_ok h
        subst value
        obtain ⟨names,each⟩ := ih t
        refine ⟨by simp [names],?_⟩
        rintro (_ | i) name source atIndex
        · simp only [List.getElem?_cons_zero,Option.some.injEq,Prod.mk.injEq] at atIndex
          obtain ⟨rfl,rfl⟩ := atIndex
          exact ⟨text,result,bodyEq,done,rfl⟩
        · exact each i name source (by simpa using atIndex)

/-- Success of the actual build driver accounts for every input in its
    original position. No failed or non-string page can be
    omitted from a successful batch. -/
theorem manual_complete {input output : Json}
    (ok : renderAll input = .ok output) :
    ∃ files pages : Json.Fields, input = .obj files ∧ output = .obj pages ∧
      pages.map Prod.fst = files.map Prod.fst ∧
      ∀ (i : Nat) (name : String) (source : Json), files[i]? = some (name,source) →
        ∃ text result, source = .str text ∧ render name text = .ok result ∧
          pages[i]? = some (name,.str result) := by
  cases input <;> try contradiction
  rename_i files
  cases h : files.mapM renderEntry with
  | error e => simp [renderAll,h,bind,Except.bind] at ok
  | ok pages =>
    simp [renderAll,h,bind,Except.bind,pure,Except.pure] at ok
    exact ⟨files,pages,rfl,ok.symm,entries_ok h⟩

end Vnpm.Documentation
