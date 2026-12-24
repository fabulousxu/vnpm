import Vnpm.Lockfile.Serialize
import Vnpm.Proofs.NameOrder

namespace Vnpm.Lockfile

theorem priority_fields (fields : Json.Fields) :
    (prioritize fields).Perm fields ∧
      (prioritize fields).Pairwise (fun a b => priority a ≤ priority b) := by
  refine ⟨List.mergeSort_perm ..,?_⟩
  simpa only [prioritize,decide_eq_true_eq] using List.pairwise_mergeSort
    (le := fun a b => priority a <= priority b)
    (fun a b c => by simp only [decide_eq_true_eq]; exact Nat.le_trans)
    (fun a b => by simp [Nat.le_total]) fields

theorem arrays_before_records (name other : String) (xs : List Json) (ys : Json.Fields) :
    priority (name,.arr xs) < priority (other,.obj ys) := by
  have le := List.idxOf_le_length (a := name) (l := keyOrder)
  simp only [priority,Bool.false_eq_true,↓reduceIte]
  omega

theorem priority_stable {fields : Json.Fields} {a b : String × Json}
    (same : priority a = priority b) (prior : [a,b].Sublist fields) :
    [a,b].Sublist (prioritize fields) := by
  exact List.pair_sublist_mergeSort (le := fun a b => priority a <= priority b)
    (fun a b c => by simp only [decide_eq_true_eq]; exact Nat.le_trans)
    (fun a b => by simp [Nat.le_total]) (by simp [same]) prior

theorem checked_fields (order : Option NameOrder.Table) (fields result : Json.Fields)
    (ok : sortChecked order fields = some result) :
    result.Perm (visibleFields fields) ∧
    result.Pairwise (fun a b => priority a ≤ priority b) := by
  unfold sortChecked at ok
  split at ok
  · obtain rfl := Option.some.inj ok
    exact ⟨(priority_fields _).1.trans (Collate.sortBy_perm _ _), (priority_fields _).2⟩
  · obtain ⟨ordered,h,rfl⟩ := Option.map_eq_some_iff.mp ok
    exact ⟨(priority_fields _).1.trans ((NameOrder.perm _ _ _ _ h).filter _),
      (priority_fields _).2⟩

def available : Option NameOrder.Table → String → Prop
  | none, _ => False
  | some table, name => name ∈ table

theorem sort_checked_iff (order : Option NameOrder.Table) (fields : Json.Fields) :
    (sortChecked order fields).isSome = true ↔
      ∀ n ∈ localNames fields, available order n := by
  unfold sortChecked localNames
  dsimp only
  split
  · simp
  · rename_i need
    cases order with
    | none =>
      have nonempty : fields ≠ [] := by
        intro empty
        simp [empty,NameOrder.printable] at need
      have fail : NameOrder.sortBy? none fields Prod.fst = none := by
        simp only [NameOrder.sortBy?,guard,need]
        rfl
      rw [fail]
      cases fields with
      | nil => contradiction
      | cons pair rest => simp [available]; exact ⟨pair.1,fun h => False.elim (h rfl)⟩
    | some table =>
      rw [Option.isSome_map,NameOrder.covered]
      simp [available]

theorem all_children (f : α → Option β) (xs : List α) :
    (xs.mapM f).isSome = true ↔ ∀ x ∈ xs, (f x).isSome = true := by
  induction xs with
  | nil => simp
  | cons x xs ih =>
    cases h : f x <;> cases rest : xs.mapM f <;>
      simp [List.mapM_cons,h,← ih,rest] at *

def mapFields (f : Json → Option Json) (fields : Json.Fields) : Option Json.Fields :=
  fields.attach.mapM fun pair => do
    return (pair.val.1, ← f pair.val.2)

theorem child_names (f : Json → Option Json) (fields result : Json.Fields)
    (ok : mapFields f fields = some result) :
    result.map Prod.fst = fields.map Prod.fst := by
  have any (xs : List {p // p ∈ fields}) (ys : Json.Fields)
      (h : (xs.mapM fun pair => do
        return (pair.val.1, ← f pair.val.2)) = some ys) :
      ys.map Prod.fst = xs.map (fun pair => pair.val.1) := by
    induction xs generalizing ys with
    | nil => simp at h; simp [← h]
    | cons x xs ih =>
      simp [List.mapM_cons,Option.bind_eq_some_iff] at h
      obtain ⟨_,_,⟨_,rfl⟩,rest,more,rfl⟩ := h
      simp [ih _ more]
  rw [any fields.attach result ok]
  exact List.attach_map_val (f := Prod.fst)

theorem fields_complete (f : Json → Option Json) (fields : Json.Fields) :
    (mapFields f fields).isSome = true ↔ ∀ p ∈ fields, (f p.2).isSome = true := by
  rw [mapFields,all_children]
  constructor
  · intro good p mem
    have ok := good ⟨p,mem⟩ (List.mem_attach _ _)
    cases h : f p.2 <;> simp [h] at ok ⊢
  · intro good p _
    obtain ⟨v,h⟩ := Option.isSome_iff_exists.mp (good p.val p.property)
    simp [h]

theorem object_complete (order : Option NameOrder.Table) (f : Json → Option Json)
    (fields : Json.Fields) :
    ((mapFields f fields).bind fun children =>
      (sortChecked order children).bind fun sorted => some (Json.object sorted)).isSome = true ↔
      (∀ n ∈ localNames fields, available order n) ∧
      (∀ p ∈ fields, (f p.2).isSome = true) := by
  rw [← fields_complete f fields]
  cases h : mapFields f fields with
  | none => simp
  | some children =>
    have same : localNames children = localNames fields := by
      simp [localNames,child_names _ _ _ h]
    rw [← same,← sort_checked_iff]
    cases read : sortChecked order children <;> simp [read]

theorem array_complete (order : Option NameOrder.Table) (items : List Json) :
    (checkedCanonical order (.arr items)).isSome = true ↔
      ∀ x ∈ items, (checkedCanonical order x).isSome = true := by
  unfold checkedCanonical
  rw [canonicalM]
  generalize h : items.attach.mapM (fun x => canonicalM (m := Option) (sortChecked order) x.val) = children
  have same := all_children (fun x : {x // x ∈ items} =>
    canonicalM (m := Option) (sortChecked order) x.val) items.attach
  rw [h] at same
  cases children <;> simpa using same

theorem object_ready (order : Option NameOrder.Table) (fields : Json.Fields) :
    (checkedCanonical order (.obj fields)).isSome = true ↔
      (∀ n ∈ localNames fields, available order n) ∧
      (∀ p ∈ fields, (checkedCanonical order p.2).isSome = true) := by
  unfold checkedCanonical
  rw [canonicalM]
  exact object_complete order (canonicalM (m := Option) (sortChecked order)) fields

theorem ready_iff (order : Option NameOrder.Table) (data : Json) :
    (checkedCanonical order data).isSome = true ↔
      ∀ n ∈ orderNames data, available order n := by
  cases data with
  | arr items =>
    rw [array_complete,orderNames]
    constructor
    · intro all name mem
      obtain ⟨item,hi,hm⟩ := List.mem_flatMap.mp mem
      exact (ready_iff order item).mp (all item hi) name hm
    · intro all item hi
      exact (ready_iff order item).mpr (fun n hn => all n (List.mem_flatMap.mpr ⟨item,hi,hn⟩))
  | obj fields =>
    rw [object_ready,orderNames]
    constructor
    · rintro ⟨covered,children⟩ name mem
      rcases List.mem_append.mp mem with here | deeper
      · exact covered name here
      · obtain ⟨pair,hp,hm⟩ := List.mem_flatMap.mp deeper
        exact (ready_iff order pair.2).mp (children pair hp) name hm
    · intro all
      refine ⟨fun n hn => all n (List.mem_append_left _ hn),?_⟩
      intro pair hp
      exact (ready_iff order pair.2).mpr (fun n hn =>
        all n (List.mem_append_right _ (List.mem_flatMap.mpr ⟨pair,hp,hn⟩)))
  | _ => simp [checkedCanonical,canonicalM,orderNames]
termination_by sizeOf data
decreasing_by
  all_goals
    first
    | decreasing_tactic
    | have h := List.sizeOf_lt_of_mem hp
      cases pair
      simp_all
      omega

theorem valid_reply {data : Json} {reply : Json} {table : NameOrder.Table}
    (ok : NameOrder.table? (orderNames data).eraseDups reply = some table) :
    ∃ value, checkedCanonical (some table) data = some value := by
  apply Option.isSome_iff_exists.mp
  rw [ready_iff]
  exact fun n h => ((NameOrder.table_valid ok).1 n).mpr (List.mem_eraseDups.mpr h)

theorem reject_incomplete {data : Json} {name : String} {table : NameOrder.Table}
    (needed : name ∈ orderNames data) (missing : name ∉ table) :
    checkedCanonical (some table) data = none := by
  cases h : checkedCanonical (some table) data with
  | none => rfl
  | some v =>
    have ready := (ready_iff (some table) data).mp (by rw [h]; rfl)
    exact False.elim (missing (ready name needed))

theorem map_agrees (xs : List α) (f : α → Option β) (g : α → Id β)
    (same : ∀ x ∈ xs, f x = some (g x)) :
    xs.mapM f = some (xs.mapM (m := Id) g) := by
  induction xs with
  | nil => rfl
  | cons x xs ih =>
    rw [List.mapM_cons,List.mapM_cons,same _ List.mem_cons_self,
      ih (fun y hy => same y (List.mem_cons_of_mem _ hy))]
    rfl

theorem no_local_names (fields : Json.Fields) :
    localNames fields = [] ↔ NameOrder.printable (fields.map Prod.fst) = true := by
  unfold localNames
  dsimp only
  split
  · simp_all
  · rename_i no
    have ne : fields ≠ [] := by
      intro eq
      simp [eq,NameOrder.printable] at no
    simp [no,ne]

theorem local_agrees (order : Option NameOrder.Table) (data : Json)
    (empty : orderNames data = []) :
    checkedCanonical order data = some (canonical data) := by
  cases data with
  | arr items =>
    rw [orderNames,List.flatMap_eq_nil_iff] at empty
    have agree := map_agrees items.attach
      (fun x => checkedCanonical order x.val)
      (fun x => canonical x.val)
      (fun x _ => local_agrees order x.val (empty _ x.property))
    unfold checkedCanonical canonical
    rw [canonicalM,canonicalM]
    unfold checkedCanonical canonical at agree
    rw [agree]
    rfl
  | obj fields =>
    rw [orderNames,List.append_eq_nil_iff,List.flatMap_eq_nil_iff,no_local_names] at empty
    have agree := map_agrees fields.attach
      (fun p => do return (p.val.1, ← checkedCanonical order p.val.2))
      (fun p => (p.val.1,canonical p.val.2))
      (by
        intro p _
        rw [local_agrees order p.val.2 (empty.2 _ p.property)]
        rfl)
    have keys := child_names (checkedCanonical order) fields _ agree
    unfold checkedCanonical canonical
    rw [canonicalM,canonicalM]
    unfold checkedCanonical canonical at agree
    rw [agree]
    unfold canonical at keys
    simp only [Option.bind_eq_bind,Option.bind_some,sortChecked,keys,empty.1,↓reduceIte]
    rfl
  | _ => simp [checkedCanonical,canonical,canonicalM]
termination_by sizeOf data
decreasing_by
  · have h := List.sizeOf_lt_of_mem x.property
    simp_all
    omega
  · have h := List.sizeOf_lt_of_mem p.property
    rcases p with ⟨⟨k,v⟩,h⟩
    simp_all
    omega

end Vnpm.Lockfile
