import Vnpm.Arborist.Query

namespace Vnpm.Graph.Inventory

theorem query_push (idx : Index) (field : Field) (n : Node) (q : Option Json) :
    (idx.push field n).query q =
      idx.query q ++ (if key (value field n) == key q then [n] else []) := by
  by_cases h : key (value field n) = key q <;>
    simp [Index.push, Index.query, Std.HashMap.getElem?_insert, h]

theorem query_fold (idx : Index) (field : Field) (nodes : List Node) (q : Option Json) :
    (nodes.foldl (fun s n => s.push field n) idx).query q =
      idx.query q ++ nodes.filter (fun n => key (value field n) == key q) := by
  induction nodes generalizing idx with
  | nil => simp
  | cons n nodes ih =>
    simp only [List.foldl_cons, ih, query_push, List.filter_cons]
    split <;> simp

theorem query_build (field : Field) (nodes : List Node) (q : Option Json) :
    (build field nodes).query q = nodes.filter (fun n => key (value field n) == key q) := by
  unfold build
  rw [query_fold]
  have empty : ({} : Index).query q = [] := by simp [Index.query]
  rw [empty, List.nil_append]

theorem selected_iff {n : Node} {field : Field} {nodes : List Node} {q : Option Json} :
    n ∈ select field q nodes ↔ n ∈ nodes ∧ key (value field n) = key q := by
  simp [select, query_build]

theorem query_preserves_order (nodes : List Node) (field : Field) (q : Option Json) :
    (select field q nodes).Sublist nodes := by
  rw [select, query_build]
  exact List.filter_sublist

theorem license_preferred {pkg : Json} (found : Package.Update.truthy (pkg.get "license")) :
    license pkg = pkg.get? "license" := by
  simp [license, spellings, readLicense, found]

theorem license_array {pkg : Json} {xs : List Json}
    (us : Package.Update.truthy (pkg.get "license") = false)
    (uk : Package.Update.truthy (pkg.get "licence") = false) (arr : pkg.get "licenses" = .arr xs) :
    license pkg = xs.head? := by
  simp [license, spellings, readLicense, us, uk, arr]

end Vnpm.Graph.Inventory

namespace Vnpm.Arborist.Query

open Graph Inventory

theorem counts_exact {nodes : List Node} {row : Count} (h : row ∈ counts nodes) :
    row.count = (nodes.filter fun n => key (value .license n) == key row.license).length := by
  unfold counts at h
  dsimp only at h
  rw [(List.mergeSort_perm ..).mem_iff, List.mem_map] at h
  obtain ⟨q, _, rfl⟩ := h
  simp only [query_build]

theorem undefined_matches {nodes : List Node} {n : Node} :
    n ∈ queryLicense nodes (.str "undefined") ↔ n ∈ nodes ∧ value .license n = none := by
  rw [queryLicense, selected_iff]
  simp [Json.string?, key]

theorem funding_matches {nodes : List Node} {n : Node} {q : Json} :
    n ∈ queryFunding nodes (some q) ↔ n ∈ nodes ∧ key (some (.str n.name)) = key (some q)
        ∧ Package.Update.truthy (n.pkg.get "funding") := by
  simp [queryFunding, selected_iff, value, and_assoc]

theorem funding_all {nodes : List Node} {n : Node} :
    n ∈ queryFunding nodes none ↔ n ∈ nodes ∧ Package.Update.truthy (n.pkg.get "funding") := by
  simp [queryFunding]

end Vnpm.Arborist.Query
