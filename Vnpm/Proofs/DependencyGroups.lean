import Vnpm.Package.DependencyGroups
import Vnpm.Proofs.Json

namespace Vnpm.Package.DependencyGroups

theorem keys_lookup (xs : Json.Fields) (k : String) :
    (keys xs).contains k = (xs.lookup k).isSome := by
  apply Bool.eq_iff_iff.mpr
  simp [keys,Std.HashSet.contains_ofList,List.lookup_isSome_iff]

theorem optional_spec (optional sorted : Json.Fields) :
    withoutOptional optional sorted =
      sorted.filter (fun p => (optional.lookup p.1).isNone) := by
  unfold withoutOptional
  split
  · rename_i empty
    simp at empty
    rcases empty with rfl|rfl <;> simp
    exact (List.filter_eq_self.mpr (by simp)).symm
  · apply List.filter_congr
    intro p _
    rw [keys_lookup]
    cases optional.lookup p.1 <;> rfl

theorem retained_order (optional sorted : Json.Fields) :
    (withoutOptional optional sorted).Sublist sorted := by
  rw [optional_spec]
  exact List.filter_sublist

theorem retained_iff (optional sorted : Json.Fields) (p : String × Json) :
    p ∈ withoutOptional optional sorted ↔ p ∈ sorted ∧ optional.lookup p.1 = none := by
  simp [optional_spec]

/-- The last value for a JSON key is the effective spec. -/
def newValue (prod fresh : Json.Fields) (name : String) : Option Json :=
  if (prod.lookup name).isSome then fresh.reverse.lookup name else none

def copy (prod fresh : Json.Fields) (p : String × Json) : Option (String × Json) :=
  (newValue prod fresh p.1).map (p.1,·)

theorem peerWrites_spec (prod peers fresh : Json.Fields) :
    peerWrites prod peers fresh = peers.filterMap (copy prod fresh) := by
  unfold peerWrites
  split
  · rename_i empty
    simp at empty
    rcases empty with (rfl|rfl)|rfl <;> simp [copy,newValue]
  · apply congrArg (fun f => peers.filterMap f)
    funext p
    rcases p with ⟨k,v⟩
    simp only [copy,newValue,keys_lookup,Json.objectIndex_value]
    split <;> rfl

theorem peerWrites_mem (prod peers fresh : Json.Fields) (k : String) (v : Json) :
    (k,v) ∈ peerWrites prod peers fresh ↔
    k ∈ prod.map Prod.fst ∧ k ∈ peers.map Prod.fst ∧ fresh.reverse.lookup k = some v := by
  rw [peerWrites_spec,List.mem_filterMap]
  constructor
  · rintro ⟨⟨key,old⟩,mem,hit⟩
    simp [copy,newValue,Option.map_eq_some_iff] at hit
    obtain ⟨⟨⟨a,found⟩,h⟩,rfl⟩ := hit
    exact ⟨List.mem_map.mpr ⟨_,found,rfl⟩,List.mem_map.mpr ⟨_,mem,rfl⟩,h⟩
  · rintro ⟨old,inPeer,h⟩
    obtain ⟨p,mem,rfl⟩ := List.mem_map.mp inPeer
    have yes : (prod.lookup p.1).isSome = true := by
      rw [← keys_lookup]
      simpa [keys,Std.HashSet.contains_ofList] using old
    exact ⟨p,mem,by simp [copy,newValue,yes,h]⟩

theorem write_order (prod peers fresh : Json.Fields) :
    ((peerWrites prod peers fresh).map Prod.fst).Sublist (peers.map Prod.fst) := by
  rw [peerWrites_spec]
  induction peers with
  | nil => simp
  | cons p rest ih =>
    cases h : newValue prod fresh p.1 with
    | none =>
      have skip : copy prod fresh p = none := by simp [copy,h]
      rw [List.filterMap_cons,skip,List.map_cons]
      exact ih.cons _
    | some v =>
      have take : copy prod fresh p = some (p.1,v) := by simp [copy,h]
      rw [List.filterMap_cons,take,List.map_cons]
      exact ih.cons_cons _

theorem value_of_lookup (xs : Json.Fields) (k : String) (v : Json)
    (h : xs.reverse.lookup k = some v) : (k,v) ∈ xs := by
  obtain ⟨a,b,eq,_⟩ := List.lookup_eq_some_iff.mp h
  apply List.mem_reverse.mp
  simp [eq]

theorem peer_value (prod peers fresh : Json.Fields) (k : String) (v : Json) :
    (peerWrites prod peers fresh).reverse.lookup k = some v ↔
    k ∈ prod.map Prod.fst ∧ k ∈ peers.map Prod.fst ∧ fresh.reverse.lookup k = some v := by
  constructor
  · exact fun h => (peerWrites_mem ..).mp (value_of_lookup _ _ _ h)
  · intro all
    have mem := (peerWrites_mem ..).mpr all
    have someValue : ((peerWrites prod peers fresh).reverse.lookup k).isSome := by
      exact List.lookup_isSome_iff.mpr ⟨(k,v),List.mem_reverse.mpr mem,by simp⟩
    obtain ⟨w,hit⟩ := Option.isSome_iff_exists.mp someValue
    have seen := (peerWrites_mem ..).mp (value_of_lookup _ _ _ hit)
    rwa [← Option.some.inj (seen.2.2.symm.trans all.2.2)]

theorem peer_value_eq (prod peers fresh : Json.Fields) (k : String) :
    (peerWrites prod peers fresh).reverse.lookup k =
      if k ∈ prod.map Prod.fst ∧ k ∈ peers.map Prod.fst then fresh.reverse.lookup k else none := by
  apply Option.ext
  intro v
  simp only [peer_value]
  split <;> grind

theorem untouched (prod peers result : Json.Fields) (key : String) (other : key ≠ "dependencies") :
    (restore prod peers result).lookup key = result.lookup key := by
  simp only [restore]
  split
  · rfl
  · exact Json.lookup_put_other other _ _

theorem no_rewrite (prod peers result : Json.Fields)
    (empty : ∀ k ∈ prod.map Prod.fst, k ∈ peers.map Prod.fst →
      (group result "peerDependencies").reverse.lookup k = none) :
    restore prod peers result = result := by
  have absent : peerWrites prod peers (group result "peerDependencies") = [] := by
    apply List.eq_nil_iff_forall_not_mem.mpr
    rintro ⟨k,v⟩ h
    obtain ⟨old,peer,hit⟩ := (peerWrites_mem ..).mp h
    rw [empty k old peer] at hit
    contradiction
  simp [restore,absent]

theorem restored_value (prod peers result : Json.Fields) (k : String)
    (changed : peerWrites prod peers (group result "peerDependencies") ≠ []) :
    (group (restore prod peers result) "dependencies").lookup k =
    (if k ∈ prod.map Prod.fst ∧ k ∈ peers.map Prod.fst then
        (group result "peerDependencies").reverse.lookup k else none).or
      ((group result "dependencies").reverse.lookup k) := by
  simp only [restore,List.isEmpty_iff,changed,↓reduceIte]
  rw [group,Json.lookup_put]
  simp only [Option.getD_some,Json.object_lookup,List.reverse_append,List.lookup_append,peer_value_eq]

theorem restored_hit (prod peers result : Json.Fields) (k : String) (v : Json)
    (old : k ∈ prod.map Prod.fst) (peer : k ∈ peers.map Prod.fst)
    (hit : (group result "peerDependencies").reverse.lookup k = some v) :
    (group (restore prod peers result) "dependencies").lookup k = some v := by
  have write := (peerWrites_mem prod peers _ k v).mpr ⟨old,peer,hit⟩
  rw [restored_value _ _ _ _ (List.ne_nil_of_mem write),ite_eq_left ⟨old,peer⟩,hit]
  rfl

theorem restored_keys (prod peers result : Json.Fields)
    (changed : peerWrites prod peers (group result "peerDependencies") ≠ []) :
    let current := group result "dependencies"
    let updates := peerWrites prod peers (group result "peerDependencies")
    let saved := group (restore prod peers result) "dependencies"
    (saved.map Prod.fst).Nodup ∧
      (∀ k, k ∈ saved.map Prod.fst ↔ k ∈ current.map Prod.fst ∨ k ∈ updates.map Prod.fst) ∧
      (saved.map Prod.fst).filter (fun k => !Json.numeric k) =
        (Json.firstKeys (current ++ updates)).filter (fun k => !Json.numeric k) := by
  simp only [restore,List.isEmpty_iff,changed,↓reduceIte]
  rw [group,Json.lookup_put]
  simp only [Option.getD_some]
  refine ⟨Json.object_unique _, fun k => by rw [Json.object_mem,List.map_append,List.mem_append],?_⟩
  obtain ⟨ns,shape,numeric,_⟩ := Json.object_order
    (group result "dependencies" ++ peerWrites prod peers (group result "peerDependencies"))
  rw [shape,List.filter_append]
  have noNames : (ns.map Prod.snd).filter (fun k => !Json.numeric k) = [] := by
    apply List.filter_eq_nil_iff.mpr
    intro key mem
    obtain ⟨p,hp,rfl⟩ := List.mem_map.mp mem
    simp [Json.numeric,numeric p hp]
  rw [noNames,List.nil_append,List.filter_filter]
  simp

end Vnpm.Package.DependencyGroups
