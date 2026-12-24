import Vnpm.Proofs.Interpolation
import Vnpm.Proofs.Json

namespace Vnpm.Config

/-- Observe every assignment to one property, in order. In the runtime
    this order decides which setter is invoked and which value wins. -/
def writes {α : Type} (key : String) (xs : List (String × α)) : List α :=
  xs.filterMap fun (k,v) => if key = k then some v else none

namespace writes

theorem cons {α : Type} (key k : String) (v : α) (xs : List (String × α)) :
    writes key ((k,v)::xs) = if key = k then v :: writes key xs else writes key xs := by
  by_cases eq : key = k <;> simp [writes,eq]

theorem append {α : Type} (key : String) (xs ys : List (String × α)) :
    writes key (xs ++ ys) = writes key xs ++ writes key ys := by
  simp [writes]

theorem reverse {α : Type} (key : String) (xs : List (String × α)) :
    writes key xs.reverse = (writes key xs).reverse := by
  simp [writes]

theorem absent {α : Type} (key : String) (xs : List (String × α)) :
    writes key xs = [] ↔ key ∉ xs.map Prod.fst := by
  simp only [writes,List.filterMap_eq_nil_iff,List.mem_map]
  grind

theorem head {α : Type} (key : String) (xs : List (String × α)) :
    (writes key xs).head? = xs.lookup key := by
  induction xs with
  | nil => rfl
  | cons p xs ih =>
    rcases p with ⟨k,v⟩
    by_cases eq : key = k
    · simp [cons,eq]
    · simp [cons,List.lookup_cons,eq,ih,beq_eq_false_iff_ne.mpr eq]

theorem unique {α : Type} (key : String) (xs : List (String × α))
    (nodup : (xs.map Prod.fst).Nodup) :
    writes key xs = (xs.lookup key).toList := by
  induction xs with
  | nil => rfl
  | cons p xs ih =>
    rcases p with ⟨k,v⟩
    simp only [List.map_cons,List.nodup_cons] at nodup
    by_cases eq : key = k
    · subst k
      simp [cons,(absent key xs).mpr nodup.1]
    · simp [cons,List.lookup_cons,eq,beq_eq_false_iff_ne.mpr eq,ih nodup.2]

theorem object (key : String) (xs : Json.Fields) :
    writes key (Json.object xs).fields = (writes key xs).getLast?.toList := by
  rw [unique key _ (Json.object_unique _),Json.object_lookup,← head,reverse,List.head?_reverse]

theorem put_other {key k : String} (other : key ≠ k) (v : Json) (xs : Json.Fields) :
    writes key (Json.put k v xs) = writes key xs := by
  induction xs with
  | nil => simp [Json.put,cons,other]
  | cons p xs ih =>
    rcases p with ⟨name,old⟩
    by_cases eq : k = name
    · subst name
      simp [Json.put,cons,other]
    · simp [Json.put,cons,eq,ih]

theorem put_same (key : String) (v : Json) (xs : Json.Fields)
    (one : (writes key xs).length ≤ 1) : writes key (Json.put key v xs) = [v] := by
  induction xs with
  | nil => simp [Json.put,writes]
  | cons p xs ih =>
    rcases p with ⟨name,old⟩
    by_cases eq : key = name
    · subst name
      simp [cons] at one
      simp [Json.put,cons,one]
    · simp [cons,eq] at one
      simp [Json.put,cons,eq,ih one]
/-- Intermediate list before JS array indices are sorted. -/
def collect (xs : Json.Fields) : Json.Fields :=
  xs.foldl (fun acc (k,v) =>
    if dynamicPaths.contains k then acc ++ [(k,v)] else Json.put k v acc) []

theorem collect_snoc (xs : Json.Fields) (k : String) (v : Json) :
    collect (xs ++ [(k,v)]) =
      if dynamicPaths.contains k then collect xs ++ [(k,v)] else Json.put k v (collect xs) := by
  simp [collect]

theorem collect_dynamic (key : String) (dynamic : key ∈ dynamicPaths) (xs : Json.Fields) :
    writes key (collect xs) = writes key xs := by
  rw [← List.reverse_reverse xs]
  generalize xs.reverse = ys
  induction ys with
  | nil => rfl
  | cons p ys ih =>
    rcases p with ⟨k,v⟩
    rw [List.reverse_cons]
    rw [collect_snoc]
    by_cases hk : k ∈ dynamicPaths
    · simp only [List.contains_iff_mem,hk,↓reduceIte,append,ih]
    · have ne : key ≠ k := fun eq => hk (eq ▸ dynamic)
      simp only [List.contains_iff_mem,hk,↓reduceIte,put_other ne,append,cons,ne,ih]
      simp [writes]

theorem collect_ordinary (key : String) (normal : key ∉ dynamicPaths) (xs : Json.Fields) :
    writes key (collect xs) = (writes key xs).getLast?.toList := by
  rw [← List.reverse_reverse xs]
  generalize xs.reverse = ys
  induction ys with
  | nil => rfl
  | cons p ys ih =>
    rcases p with ⟨k,v⟩
    rw [List.reverse_cons]
    have one : (writes key (collect ys.reverse)).length ≤ 1 := by
      rw [ih]
      exact Option.length_toList_le
    rw [collect_snoc]
    by_cases eq : key = k
    · subst k
      simp [normal,put_same key v _ one,append,cons,show writes key ([] : Json.Fields) = [] from rfl]
    · by_cases hk : k ∈ dynamicPaths
      · simp [hk,append,cons,eq,ih,show writes key ([] : Json.Fields) = [] from rfl]
      · simp [hk,put_other eq,append,cons,eq,ih,show writes key ([] : Json.Fields) = [] from rfl]

theorem select (key : String) (test : String → Bool) (xs : Json.Fields) :
    writes key (xs.filter fun p => test p.1) = if test key then writes key xs else [] := by
  induction xs with
  | nil => simp [writes]
  | cons p xs ih =>
    rcases p with ⟨k,v⟩
    by_cases eq : key = k
    · subst k
      cases testKey : test key <;> simp [cons,testKey,ih]
    · cases testK : test k <;> simp [cons,testK,eq,ih]
def byIndex (xs : Json.Fields) : Json.Fields :=
  let (indices,other) := xs.partition fun p => (Json.index? p.1).isSome
  (Json.object indices).fields ++ other

theorem sort_index (key : String) (xs : Json.Fields) :
    writes key (byIndex xs) =
      if (Json.index? key).isSome then (writes key xs).getLast?.toList else writes key xs := by
  unfold byIndex
  rw [List.partition_eq_filter_filter]
  let test := fun name => (Json.index? name).isSome
  change writes key ((Json.object (xs.filter fun p => test p.1)).fields ++
    (xs.filter fun p => !test p.1)) = if test key then _ else _
  rw [append,object,select key test,select key (fun k => !test k)]
  cases test key <;> simp

theorem ordered (key : String) (xs : Json.Fields) :
    writes key (orderedAssignments xs) =
      if key ∈ dynamicPaths then writes key xs else (writes key xs).getLast?.toList := by
  unfold orderedAssignments
  split
  · rename_i none
    rw [object]
    split
    · rename_i dyn
      have noKey : key ∉ xs.map Prod.fst := by
        intro mem
        obtain ⟨p,pm,eq⟩ := List.mem_map.mp mem
        have somePath : xs.any (fun x => dynamicPaths.contains x.1) = true :=
          List.any_eq_true.mpr ⟨p,pm,List.contains_iff_mem.mpr (eq ▸ dyn)⟩
        rw [somePath] at none
        contradiction
      rw [(absent key xs).mpr noKey]
      rfl
    · rfl
  · change writes key (byIndex (collect xs)) = _
    rw [sort_index]
    by_cases dynamic : key ∈ dynamicPaths
    · have notIndex : (Json.index? key).isSome = false := by
        simp [dynamicPaths] at dynamic
        rcases dynamic with rfl | rfl <;> decide
      simp [dynamic,notIndex,collect_dynamic key dynamic]
    · simp [dynamic,collect_ordinary key dynamic]
      cases (writes key xs).getLast? <;> simp

end writes
namespace DocumentInput

/-- All raw property spellings whose names expand to this key, in
    decoded INI order. -/
def spellings (env : Environment) (doc : Ini.Document) (key : String) : List String :=
  (doc.entries.map Prod.fst).filter fun raw => interpolate env raw == key

theorem spellings_iff (env : Environment) (doc : Ini.Document) (key name : String) :
    name ∈ spellings env doc key ↔
      name ∈ doc.entries.map Prod.fst ∧ Interpolation.Render env name.toList key := by
  simp [spellings,Interpolation.interpolate_iff]

theorem written_names (env : Environment) (xs : Json.Fields) (key : String) :
    writes key (xs.map fun (raw, _) => (interpolate env raw, Json.str raw)) =
      ((xs.map Prod.fst).filter fun raw => interpolate env raw == key).map Json.str := by
  induction xs with
  | nil => rfl
  | cons p xs ih =>
    rcases p with ⟨name,v⟩
    by_cases eq : interpolate env name = key
    · simp only [List.map_cons,writes.cons,eq,↓reduceIte,List.filter_cons,beq_self_eq_true,ih]
    · simp only [List.map_cons,writes.cons,List.filter_cons,beq_eq_false_iff_ne.mpr eq,
        Ne.symm eq,↓reduceIte,ih,Bool.false_eq_true]

def read (ctx : Context) (doc : Ini.Document) (key name : String) : Option Value := do
  let raw ← doc.entries.lookup name
  return doc.annotate name (Ini.fileValue ctx key (doc.sections.contains name) raw)

theorem read_writes (ctx : Context) (doc : Ini.Document) (key : String) (xs : Json.Fields) :
    writes key (xs.filterMap fun (k,v) => do
      let name ← v.string?
      let raw ← doc.entries.lookup name
      return (k, doc.annotate name (Ini.fileValue ctx k (doc.sections.contains name) raw))) =
    (writes key xs).filterMap (fun v => v.string?.bind (read ctx doc key)) := by
  induction xs with
  | nil => rfl
  | cons p xs ih =>
    rcases p with ⟨k,v⟩
    simp at ih
    rw [writes.cons]
    cases vn : v.string? with
    | none => by_cases eq : key = k <;> simp [vn,eq] <;> simpa [eq] using ih
    | some name =>
      cases atName : doc.entries.lookup name <;>
        by_cases eq : key = k <;> simp [vn,atName,eq,writes.cons,read] <;> simpa [eq] using ih
theorem document_writes (ctx : Context) (doc : Ini.Document) (key : String) :
    writes key (parseDocument ctx doc) =
      (if key ∈ dynamicPaths then (spellings ctx.env doc key).reverse
       else (spellings ctx.env doc key).getLast?.toList).filterMap (read ctx doc key) := by
  unfold parseDocument
  dsimp only
  rw [read_writes,writes.reverse,writes.ordered,written_names]
  unfold spellings
  split
  · simp [List.filterMap_map,Function.comp_def,Json.string?]
  · rw [List.getLast?_map]
    generalize List.getLast? _ = last
    cases last <;> simp [Json.string?,List.filterMap_cons]

theorem ordinary (ctx : Context) (doc : Ini.Document) (key : String)
    (normal : key ∉ dynamicPaths) :
    (parseDocument ctx doc).lookup key =
      (spellings ctx.env doc key).getLast?.bind (read ctx doc key) := by
  rw [← writes.head,document_writes,ite_eq_right normal]
  cases (spellings ctx.env doc key).getLast? with
  | none => rfl
  | some name => cases hv : read ctx doc key name <;> simp [hv]

theorem text (ctx : Context) (key raw : String) (kind : kinds.lookup key = some .text) :
    field ctx key (.text raw) = .text (interpolate ctx.env (JS.trim raw)) := by
  have notMask : key ≠ "umask" := by
    intro eq
    subst key
    have : kinds.lookup "umask" ≠ some .text := by decide
    contradiction
  simp +decide [field,kind,Kind.boolean,notMask]
/-- For a decoded text property, the last expanded spelling determines
    the raw value. Trimming precedes rendering, with no second scan. -/
theorem text_iff (ctx : Context) (doc : Ini.Document) (key name raw output : String)
    (kind : kinds.lookup key = some .text)
    (last : (spellings ctx.env doc key).getLast? = some name)
    (atName : doc.entries.lookup name = some (.str raw)) :
    (parseDocument ctx doc).lookup key = some (.text output) ↔
      Interpolation.Render ctx.env (JS.trim raw).toList output := by
  have normal : key ∉ dynamicPaths := by
    intro mem
    simp [dynamicPaths] at mem
    rcases mem with rfl | rfl
    · exact (show kinds.lookup "globalconfig" ≠ some .text by decide) kind
    · exact (show kinds.lookup "global-ignore-file" ≠ some .text by decide) kind
  rw [ordinary ctx doc key normal,last]
  simp [read,atName,Ini.fileValue,kind,Kind.multiple,text ctx key raw kind,
    Ini.Document.annotate,Interpolation.interpolate_iff]

theorem missing (ctx : Context) (doc : Ini.Document) (key : String)
    (none : ∀ name ∈ doc.entries.map Prod.fst, ¬ Interpolation.Render ctx.env name.toList key) :
    (parseDocument ctx doc).lookup key = Option.none := by
  have empty : spellings ctx.env doc key = [] := by
    apply List.eq_nil_iff_forall_not_mem.mpr
    intro name mem
    obtain ⟨entry,render⟩ := (spellings_iff ..).mp mem
    exact none name entry render
  rw [← writes.head,document_writes,empty]
  split <;> rfl

end DocumentInput

end Vnpm.Config
