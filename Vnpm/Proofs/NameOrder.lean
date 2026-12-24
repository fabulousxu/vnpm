import Vnpm.Data.NameOrder
import Vnpm.Proofs.Collate
import Vnpm.Proofs.PackageOrder

namespace Vnpm.NameOrder

open Archive.PackageOrder (Rank needed before reorder sorted)

theorem printable_iff (names : List String) :
    printable names = true ↔ ∀ s ∈ names, ∀ c ∈ s.toList, 32 ≤ c.toNat ∧ c.toNat ≤ 126 := by
  simp +decide [printable,needed,List.any_eq_false,not_or]

variable {α : Type}

theorem local_iff (xs ys : List α) (name : α → String) :
    sortBy? none xs name = some ys ↔
      (∀ x ∈ xs, ∀ c ∈ (name x).toList, 32 ≤ c.toNat ∧ c.toNat ≤ 126) ∧
      Collate.sortBy xs name = ys := by
  simp [sortBy?,guard,printable_iff]
  split
  · rename_i h
    exact ⟨fun ok => ⟨h,Option.some.inj ok⟩, fun ok => congrArg some ok.2⟩
  · rename_i h
    simp only [h, false_and]
    exact iff_of_false (by intro bad; contradiction) id

theorem perm (order : Option Table) (xs ys : List α) (name : α → String)
    (ok : sortBy? order xs name = some ys) : ys.Perm xs := by
  cases order with
  | none =>
    obtain ⟨_,rfl⟩ := (local_iff ..).mp ok
    exact Collate.sortBy_perm _ _
  | some table =>
    change (xs.mapM (fun x => table[name x]?)).bind (reorder xs) = some ys at ok
    rw [Option.bind_eq_some_iff] at ok
    obtain ⟨keys,_,reordered⟩ := ok
    exact Archive.PackageOrder.reorder_perm xs ys keys reordered

theorem lookup_all (t : Table) (xs : List α) (name : α → String) (keys : List Rank)
    (ok : xs.mapM (fun x => t[name x]?) = some keys) :
    keys.length = xs.length ∧
      (∀ x ∈ xs, name x ∈ t) ∧
      keys.zip xs = xs.map (fun x => (t[name x]?.getD ⟨0,0,0⟩,x)) := by
  induction xs generalizing keys with
  | nil => simp at ok; simp [← ok]
  | cons x xs ih =>
    simp [List.mapM_cons,Option.bind_eq_some_iff] at ok
    obtain ⟨k,read,ks,rest,rfl⟩ := ok
    obtain ⟨len,mem,tags⟩ := ih ks rest
    have h : name x ∈ t := Std.HashMap.mem_iff_isSome_getElem?.mpr (by simp [read])
    refine ⟨by simp [len], ?_, by simp only [List.zip_cons_cons,List.map_cons,read,
      Option.getD_some,tags]⟩
    simpa only [List.forall_mem_cons] using And.intro h mem

/-- A priority function is needed only on submitted names. All
    observed ranks are present, so no default can affect an output. -/
theorem tagged (t : Table) (xs ys : List α) (name : α → String)
    (ok : sortBy? (some t) xs name = some ys) :
    ∃ priority : α → Rank,
      (∀ x ∈ xs, t[name x]? = some (priority x)) ∧
      ys = (sorted (xs.map fun x => (priority x,x))).map Prod.snd := by
  change (xs.mapM (fun x => t[name x]?)).bind (reorder xs) = some ys at ok
  obtain ⟨keys,found,ordered⟩ := Option.bind_eq_some_iff.mp ok
  obtain ⟨len,all,tag⟩ := lookup_all _ _ _ _ found
  refine ⟨fun x => t[name x]?.getD ⟨0,0,0⟩, ?_, ?_⟩
  · intro x hx
    simp [all x hx]
  · simp [reorder,len,tag] at ordered
    exact ordered.symm

theorem missing {t : Table} {xs : List α} {x : α} (name : α → String)
    (mem : x ∈ xs) (absent : name x ∉ t) :
    sortBy? (some t) xs name = none := by
  cases h : sortBy? (some t) xs name with
  | none => rfl
  | some ys =>
    obtain ⟨_,all,_⟩ := tagged _ _ _ _ h
    exact False.elim (absent (Std.HashMap.mem_iff_isSome_getElem?.mpr (by rw [all x mem]; rfl)))

theorem stable (t : Table) (name : α → String) {xs ys : List α} {a b : α} {rank : Rank}
    (ok : sortBy? (some t) xs name = some ys) (prior : [a,b].Sublist xs)
    (ra : t[name a]? = some rank) (rb : t[name b]? = some rank) :
    [a,b].Sublist ys := by
  obtain ⟨p,all,rfl⟩ := tagged _ _ _ _ ok
  have pa := Option.some.inj ((all a (prior.subset (by simp))).symm.trans ra)
  have pb := Option.some.inj ((all b (prior.subset (by simp))).symm.trans rb)
  have pair := prior.map (fun x => (p x,x))
  simp only [List.map_cons,List.map_nil,pa,pb] at pair
  exact (Archive.PackageOrder.equal_rank_stable _ _ _ _ pair).map Prod.snd

theorem ordered (t : Table) (name : α → String) {xs ys : List α}
    (ok : sortBy? (some t) xs name = some ys) :
    ys.Pairwise fun a b => ∃ x y, t[name a]? = some x ∧ t[name b]? = some y ∧ before x y := by
  obtain ⟨p,all,rfl⟩ := tagged _ _ _ _ ok
  have agrees (a : Rank × α) (mem : a ∈ sorted (xs.map fun x => (p x,x))) :
      t[name a.2]? = some a.1 := by
    obtain ⟨x,hx,rfl⟩ := List.mem_map.mp (List.mem_mergeSort.mp mem)
    exact all x hx
  rw [List.pairwise_map]
  apply List.Pairwise.imp_of_mem _ (Archive.PackageOrder.ordered _)
  exact fun {a b} ha hb h => ⟨_,_,agrees a ha,agrees b hb,h⟩

theorem covered (t : Table) (name : α → String) (xs : List α) :
    (sortBy? (some t) xs name).isSome = true ↔ ∀ x ∈ xs, name x ∈ t := by
  constructor
  · intro ok x mem
    obtain ⟨ys,h⟩ := Option.isSome_iff_exists.mp ok
    obtain ⟨_,all,_⟩ := tagged _ _ _ _ h
    exact Std.HashMap.mem_iff_isSome_getElem?.mpr (by rw [all _ mem]; rfl)
  · intro present
    have reads (ys : List α) (all : ∀ y ∈ ys, name y ∈ t) :
        ∃ keys, ys.mapM (fun x => t[name x]?) = some keys := by
      induction ys with
      | nil => exact ⟨[],rfl⟩
      | cons y ys ih =>
        obtain ⟨k,hk⟩ := Option.isSome_iff_exists.mp
          (Std.HashMap.mem_iff_isSome_getElem?.mp (all y List.mem_cons_self))
        obtain ⟨ks,hks⟩ := ih (fun z hz => all z (List.mem_cons_of_mem _ hz))
        exact ⟨k :: ks, by simp [List.mapM_cons,hk,hks]⟩
    obtain ⟨ks,hks⟩ := reads xs present
    have len := (lookup_all _ _ _ _ hks).1
    simp [sortBy?,hks,reorder,len]

open Archive.PackageOrder (indices? decode)

theorem map_checked {α β : Type} {f : α → Option β} {xs : List α} {ys : List β}
    (h : xs.mapM f = some ys) :
    xs.length = ys.length ∧ ∀ x ∈ xs, ∃ y ∈ ys, f x = some y := by
  induction xs generalizing ys with
  | nil => simp at h; subst ys; simp
  | cons x xs ih =>
    simp [List.mapM_cons,Option.bind_eq_some_iff] at h
    obtain ⟨y,found,ys,more,rfl⟩ := h
    obtain ⟨len,complete⟩ := ih more
    refine ⟨by simp [len],fun item mem => ?_⟩
    rcases List.mem_cons.mp mem with rfl | later
    · exact ⟨y,List.mem_cons_self,found⟩
    · obtain ⟨z,member,some_z⟩ := complete item later
      exact ⟨z,List.mem_cons_of_mem _ member,some_z⟩

theorem table_valid {names : List String} {reply : Json} {table : Table}
    (h : table? names reply = some table) :
    (∀ name, name ∈ table ↔ name ∈ names) ∧
    ∃ rows, reply = .arr rows ∧ rows.length = names.length ∧
      ∀ row ∈ rows, ∃ rank < names.length, indices? row = some [0,0,rank] := by
  cases reply with
  | arr rows =>
    simp [table?,guard,Option.bind_eq_some_iff] at h
    obtain ⟨count,ranks,read,rfl⟩ := h
    obtain ⟨len,all⟩ := map_checked read
    constructor
    · intro name
      rw [Std.HashMap.mem_ofList,List.map_fst_zip (by omega)]
      simp
    · refine ⟨rows,rfl,count,fun row mem => ?_⟩
      obtain ⟨rank,_,valid⟩ := all row mem
      obtain ⟨indices,parse,bounds⟩ := Option.bind_eq_some_iff.mp valid
      match indices with
      | [a,b,c] =>
        obtain ⟨rfl,rfl,ok,_⟩ := (Archive.PackageOrder.workspace_bounds _ _ _ _ _).mp bounds
        exact ⟨c,ok,parse⟩
      | [] | [_] | [_,_] | _::_::_::_::_ => contradiction
  | _ => contradiction

end Vnpm.NameOrder
