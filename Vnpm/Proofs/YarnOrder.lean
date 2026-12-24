import Vnpm.Lockfile.YarnTree
import Vnpm.Proofs.LockOrder

namespace Vnpm.Lockfile.Yarn

open Archive.PackageOrder (Rank before)
variable {α : Type}

theorem ordered_perm (order : Option NameOrder.Table) (xs ys : List α) (key : α → String)
    (ok : ordered? order xs key = some ys) : ys.Perm xs := by
  unfold ordered? at ok
  split at ok
  · cases ok
    exact Collate.sortBy_perm _ _
  · exact NameOrder.perm _ _ _ _ ok

theorem ordered_iff (order : Option NameOrder.Table) (xs : List α) (key : α → String) :
    (ordered? order xs key).isSome = true ↔
      ∀ k ∈ neededNames (xs.map key), available order k := by
  unfold ordered? neededNames
  split
  · simp
  · rename_i need
    cases order with
    | some table => rw [NameOrder.covered]; simp [available]
    | none =>
      have fail : NameOrder.sortBy? none xs key = none := by
        simp only [NameOrder.sortBy?,guard,need]
        rfl
      rw [fail]
      cases xs with
      | nil => simp [NameOrder.printable] at need
      | cons a more => simp [available]; exact ⟨key a,fun h => False.elim (h rfl)⟩

theorem ordered_ranks (order : NameOrder.Table) (key : α → String) {xs ys : List α}
    (need : NameOrder.printable (xs.map key) = false)
    (ok : ordered? (some order) xs key = some ys) :
    ys.Pairwise fun a b => ∃ x y, order[key a]? = some x ∧ order[key b]? = some y ∧ before x y := by
  simp only [ordered?,need,Bool.false_eq_true,↓reduceIte] at ok
  exact NameOrder.ordered _ _ ok

theorem ordered_stable (t : NameOrder.Table) (key : α → String) {xs ys : List α}
    {a b : α} {rank : Rank} (need : NameOrder.printable (xs.map key) = false)
    (ok : ordered? (some t) xs key = some ys) (prior : [a,b].Sublist xs)
    (left : t[key a]? = some rank) (right : t[key b]? = some rank) :
    [a,b].Sublist ys := by
  simp only [ordered?,need,Bool.false_eq_true,↓reduceIte] at ok
  exact NameOrder.stable _ _ ok prior left right

theorem priority_fields (fields : Json.Fields) :
    (prioritize fields).Perm fields ∧
      (prioritize fields).Pairwise (fun a b => rank a.1 ≤ rank b.1) := by
  refine ⟨List.mergeSort_perm ..,?_⟩
  simpa only [prioritize,decide_eq_true_eq] using List.pairwise_mergeSort
    (le := fun a b => rank a.1 <= rank b.1)
    (fun a b c => by simp only [decide_eq_true_eq]; exact Nat.le_trans)
    (fun a b => by simp [Nat.le_total]) fields

theorem file_perm (order : Option NameOrder.Table) {xs ys : List String}
    (ok : orderFile? order xs = some ys) : ys.Perm xs := by
  unfold orderFile? at ok
  split at ok
  · cases ok
    exact Collate.sortBy_perm _ _
  · exact NameOrder.perm _ _ _ _ ok

theorem file_sorted (table : NameOrder.Table) {xs ys : List String}
    (need : (fileNames xs).isEmpty = false)
    (ok : orderFile? (some table) xs = some ys) :
    ys.Pairwise fun a b => ∃ x y,
      table[fileKey a]? = some x ∧ table[fileKey b]? = some y ∧ before x y := by
  simp only [orderFile?,need,Bool.false_eq_true,↓reduceIte] at ok
  exact NameOrder.ordered _ _ ok

theorem file_stable (table : NameOrder.Table) {xs ys : List String}
    {a b : String} {rank : Rank} (need : (fileNames xs).isEmpty = false)
    (ok : orderFile? (some table) xs = some ys) (prior : [a,b].Sublist xs)
    (left : table[fileKey a]? = some rank) (right : table[fileKey b]? = some rank) :
    [a,b].Sublist ys := by
  simp only [orderFile?,need,Bool.false_eq_true,↓reduceIte] at ok
  exact NameOrder.stable _ _ ok prior left right

theorem local_file (order : Option NameOrder.Table) (body : List String)
    (ascii : NameOrder.printable ((body.map fileKey).map (·.replace "\n" "")) = true) :
    orderFile? order body = some (Collate.sortBy body fileKey) := by
  simp only [orderFile?,fileNames,ascii,↓reduceIte]
  rfl

theorem file_iff (t : NameOrder.Table) (body : List String) :
    (orderFile? (some t) body).isSome = true ↔ ∀ k ∈ fileNames body, k ∈ t := by
  unfold orderFile?
  split
  · rename_i h
    simp [List.isEmpty_iff.mp h]
  · rename_i need
    have keys : fileNames body = body.map fileKey := by
      simp only [fileNames] at need ⊢
      split
      · simp_all
      · rfl
    rw [NameOrder.covered,keys]
    simp

theorem file_reply {body : List String} {reply : Json} {t : NameOrder.Table}
    (valid : NameOrder.table? (fileNames body).eraseDups reply = some t) :
    ∃ sorted, orderFile? (some t) body = some sorted ∧ sorted.Perm body := by
  have ready := (file_iff t body).mpr fun k hk =>
    ((NameOrder.table_valid valid).1 k).mpr (by simpa using hk)
  obtain ⟨sorted,ok⟩ := Option.isSome_iff_exists.mp ready
  exact ⟨sorted,ok,file_perm _ ok⟩

def fieldNames (v : Json) := neededNames (v.fields.map Prod.fst)

def row? (order : Option NameOrder.Table) (p : String × Json) :=
  fieldTextM (fun fields => ordered? order fields Prod.fst) p.1 p.2

theorem field_ready (order : Option NameOrder.Table) (pair : String × Json) :
    (row? order pair).isSome = true ↔ ∀ k ∈ fieldNames pair.2, available order k := by
  rcases pair with ⟨key,value⟩
  cases value with
  | obj fields =>
    cases fields with
    | nil => simp [row?,fieldTextM,fieldNames,Json.fields,neededNames]
    | cons f more =>
      simp only [row?,fieldTextM,fieldNames,Json.fields]
      rw [← ordered_iff]
      cases ordered? order (f :: more) Prod.fst <;> rfl
  | _ => simp [row?,fieldTextM,fieldNames,Json.fields,neededNames]

def entryNames (e : Entry) : List String :=
  neededNames e.specs ++ fieldNames e.data ++ e.data.fields.flatMap (fun p => fieldNames p.2)

theorem entry_ready (order : Option NameOrder.Table) (e : Entry) :
    (e.checked order).isSome = true ↔ ∀ k ∈ entryNames e, available order k := by
  have specs := ordered_iff order e.specs id
  have fields := ordered_iff order e.data.fields Prod.fst
  rw [List.map_id] at specs
  have criteria : (∀ k ∈ entryNames e, available order k) ↔
      (ordered? order e.specs id).isSome = true ∧
      (ordered? order e.data.fields Prod.fst).isSome = true ∧
      ∀ p ∈ e.data.fields, (row? order p).isSome = true := by
    rw [specs,fields]
    simp only [entryNames,List.mem_append,List.mem_flatMap,field_ready,fieldNames]
    constructor
    · intro h
      exact ⟨fun k hk => h _ (.inl (.inl hk)), fun k hk => h _ (.inl (.inr hk)),
        fun p mem k hk => h _ (.inr ⟨p,mem,hk⟩)⟩
    · rintro ⟨hs,hf,hp⟩ k ((a|b)|⟨p,mem,c⟩)
      · exact hs k a
      · exact hf k b
      · exact hp p mem k c
  rw [criteria]
  simp only [Entry.checked,Entry.renderM]
  cases s : ordered? order e.specs id with
  | none => simp
  | some keys =>
    cases h : ordered? order e.data.fields Prod.fst with
    | none => simp
    | some fields =>
      have perm := (priority_fields fields).1.trans (ordered_perm _ _ _ _ h)
      change ((do
        let body ← (prioritize fields).mapM (row? order)
        pure (formatEntry (keys.map quote) body.flatten) : Option String).isSome = true) ↔ _
      simp only [Option.isSome_some,true_and]
      have rest := all_children (row? order) (prioritize fields)
      simp only [perm.mem_iff] at rest
      rw [← rest]
      cases (prioritize fields).mapM (row? order) <;> rfl

theorem body_ready (order : Option NameOrder.Table) (t : Table) :
    (t.body order).isSome = true ↔
      ∀ e ∈ t.active, ∀ k ∈ entryNames e, available order k := by
  rw [Table.body,all_children]
  simp only [entry_ready]

theorem body_coverage {t : Table} {order weights : Option NameOrder.Table}
    {body sorted : List String} (ok : t.body order = some body)
    (final : orderFile? weights body = some sorted) :
    t.active.length = sorted.length ∧
    ∀ e ∈ t.active, ∃ s ∈ sorted, e.checked order = some s := by
  obtain ⟨len,all⟩ := NameOrder.map_checked ok
  have perm := file_perm weights final
  exact ⟨len.trans perm.length_eq.symm,fun e he => by
    obtain ⟨s,hs,h⟩ := all e he
    exact ⟨s,perm.mem_iff.mpr hs,h⟩⟩

theorem ordered_local {xs ys : List α} {key : α → String}
    (ok : ordered? none xs key = some ys) :
    Collate.sortBy xs key = ys := by
  unfold ordered? at ok
  split at ok
  · exact Option.some.inj ok
  · exact ((NameOrder.local_iff _ _ _).mp ok).2

theorem row_local (p : String × Json) (xs : List String) (ok : row? none p = some xs) :
    fieldText p.1 p.2 = xs := by
  rcases p with ⟨k,v⟩
  cases v with
  | obj fields =>
    cases fields with
    | nil => exact Option.some.inj ok
    | cons f rest =>
      simp only [row?,fieldTextM] at ok
      cases h : ordered? none (f :: rest) Prod.fst with
      | none => simp [h] at ok
      | some sorted =>
        rw [h] at ok
        obtain rfl := ordered_local h
        exact Option.some.inj ok
  | _ => exact Option.some.inj ok

theorem rows_local (fields : Json.Fields) (lines : List (List String))
    (ok : fields.mapM (row? none) = some lines) :
    fields.mapM (m := Id) (fun (k,v) => fieldTextM localFields k v) = lines := by
  have aligned : ∀ p ∈ fields, row? none p = some (fieldText p.1 p.2) := by
    intro p hp
    obtain ⟨xs,_,h⟩ := (NameOrder.map_checked ok).2 p hp
    rw [row_local p xs h,h]
  have same := map_agrees fields _ (fun (k,v) => fieldTextM localFields k v) aligned
  exact Option.some.inj (same.symm.trans ok)

theorem entry_local (e : Entry) (s : String) (ok : e.checked none = some s) :
    e.render = s := by
  simp only [Entry.checked,Entry.renderM] at ok
  cases hs : ordered? none e.specs id with
  | none => simp [hs] at ok
  | some specs =>
    cases hf : ordered? none e.data.fields Prod.fst with
    | none => simp [hf,hs] at ok
    | some fields =>
      rw [hs,hf] at ok
      obtain rfl := ordered_local hs
      obtain rfl := ordered_local hf
      let sorted := prioritize (Collate.sortBy e.data.fields Prod.fst)
      change (do
        let lines ← sorted.mapM (row? none)
        pure (formatEntry ((Collate.sortBy e.specs id).map quote) lines.flatten) : Option String)
          = some s at ok
      cases h : sorted.mapM (row? none) with
      | none => simp [h] at ok
      | some lines =>
        rw [h] at ok
        obtain rfl := rows_local _ _ h
        exact Option.some.inj ok

theorem body_local (t : Table) {body : List String} (ok : t.body none = some body) :
    t.active.map Entry.render = body := by
  unfold Table.body at ok
  generalize t.active = entries at *
  induction entries generalizing body with
  | nil => simpa using ok
  | cons e rest ih =>
    simp [List.mapM_cons,Option.bind_eq_some_iff] at ok
    obtain ⟨s,hs,lines,h,rfl⟩ := ok
    rw [List.map_cons,entry_local _ _ hs,ih h]

theorem render_local (t : Table) {body sorted : List String}
    (rows : t.body none = some body) (localKeys : fileNames body = [])
    (ok : orderFile? none body = some sorted) : t.render = formatFile sorted := by
  simp [orderFile?,localKeys] at ok
  rw [Table.render,body_local _ rows,ok]

end Vnpm.Lockfile.Yarn
