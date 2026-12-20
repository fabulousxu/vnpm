import Vnpm.Graph.Transform
import Vnpm.Proofs.Transform

namespace Vnpm.Graph.Transform

open Package.Extensions

theorem eligible {n : Node} (yes : installed n) :
    ¬n.isRoot ∧ ¬n.isLink ∧ n.name.isEmpty = false ∧
      n.realpath.endsWith ("/node_modules/" ++ n.name) := by
  simpa [installed,and_assoc] using yes

theorem uninstalled (n : Node) (table : Table) (skip : installed n = false) :
    extend table n = .ok n := by
  simp [extend,skip,pure,Except.pure]

theorem identity (n : Node) (result : Option Applied) :
    (updated n result).location = n.location ∧ (updated n result).name = n.name ∧
      (updated n result).realpath = n.realpath ∧ (updated n result).link = n.link ∧
      (updated n result).integrity = n.integrity ∧ (updated n result).resolved = n.resolved := by
  cases result <;> simp [updated]

theorem protected_manifest {n : Node} {r : Package.Transform.Response} {result : Option Applied}
    (ok : Package.Transform.apply n.pkg r = .ok result) {field : String} (outside : field ∉ fields) :
    (updated n result).pkg.get? field = n.pkg.get? field := by
  cases result with
  | none => rfl
  | some a => exact Package.Transform.protected_field ok outside

theorem mirror_ordinary (n : Node) (nodes : Map Node) (ordinary : n.isLink = false) :
    mirror nodes n = n := by
  have noLink : n.link = none := by simpa [Node.isLink] using ordinary
  simp [mirror,noLink]

theorem annotation_member {key name : String} {data tag : Json}
    (ok : annotation key name (some data) = some tag) :
    ∃ field ∈ fields, Json.str name ∈ (data.get field).items ∧ tag.get? "field" = some (.str field) := by
  simp only [annotation,bind,Option.bind] at ok
  cases found : fields.find? (fun f => ((data.get f).items.filterMap Json.string?).contains name) with
  | none => rw [found] at ok; contradiction
  | some f =>
    rw [found] at ok
    cases ok
    refine ⟨f,List.mem_of_find?_eq_some found,?_,?_⟩
    · have h := List.find?_some found
      simp only [List.contains_iff_mem,List.mem_filterMap] at h
      obtain ⟨j,mem,eq⟩ := h
      cases j <;> simp [Json.string?] at eq
      subst name
      exact mem
    · simp [Json.get_set]

end Vnpm.Graph.Transform
