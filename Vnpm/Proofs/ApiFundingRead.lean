import Vnpm.Runtime.ApiFunding

namespace Vnpm.Runtime.ApiFunding

open Graph

theorem no_code_host (o : Arborist.Options) (home : String) :
    (options o home).extensionHost = none := by
  rfl

theorem selected_extension (o : Arborist.Options) (home : String) :
    (options o home).extension.ignore = o.flag "ignoreExtension" ∧
      (options o home).extension.file = o.arb.text "extensionFile" := by
  exact ⟨rfl,rfl⟩

theorem fields_exact (pkg : Json) (key : String) (value : Json) :
    (key,value) ∈ fields pkg ↔
      (key,value) ∈ pkg.fields ∧ (key = "name" ∨ key = "version" ∨ key = "funding") := by
  simp [fields]

theorem fields_order (pkg : Json) : (fields pkg).Sublist pkg.fields := List.filter_sublist

theorem link_root (t : Tree) (n : Node) (root : n.isRoot = true) :
    outgoing t n true = [] := by simp [outgoing,root]

theorem edge_bag (t : Tree) (n : Node) (link : Bool) (regular : (n.isRoot && link) = false) :
    (outgoing t n link).Perm ((t.edgesOut n.location).filterMap (fun e => e.dest.map Json.str)) := by
  simp only [outgoing,regular,Bool.false_eq_true,↓reduceIte]
  split
  · exact List.Perm.filterMap _ (List.mergeSort_perm _ _)
  · exact List.Perm.refl _

theorem ordinary_edges (t : Tree) (n : Node) (link : Bool) (child : n.isRoot = false) :
    outgoing t n link = (t.edgesOut n.location).filterMap (fun e => e.dest.map Json.str) := by
  simp [outgoing,child]

theorem destination (t : Tree) (n : Node) (link : Bool) (path : String)
    (regular : (n.isRoot && link) = false) :
    .str path ∈ outgoing t n link ↔ ∃ e ∈ t.edgesOut n.location, e.dest = some path := by
  rw [(edge_bag t n link regular).mem_iff,List.mem_filterMap]
  simp [Option.map_eq_some_iff]

theorem graph_code (path : String) (e : Graph.Error) :
    (graphError path e).code = e.code ∧ (graphError path e).message = e.message := by
  exact ⟨rfl,rfl⟩

theorem not_directory (op path : String) :
    (notDir op path).code = "ENOTDIR" ∧
    (notDir op path).details.lookup "path" = some (.str path) ∧
    (notDir op path).details.lookup "syscall" = some (.str op) := by
  exact ⟨rfl,rfl,rfl⟩

end Vnpm.Runtime.ApiFunding
