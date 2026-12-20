import Vnpm.Install.GlobalLayout
import Vnpm.Proofs.BinLinks

namespace Vnpm.Install.GlobalLayout

open Config Graph BinLinks

theorem self_requirement (pkg : Json) (node : String) (ok : selfAllowed pkg node false = true) :
    Package.Platform.engine node ((pkg.get "engines").get "node") = true ∧
      Package.Platform.engine (pkg.text "version") ((pkg.get "engines").get "npm") = true := by
  simpa [selfAllowed,Package.Platform.engineOk] using ok

theorem protected_file (slot dest : String) : mayWrite slot dest true none false = false := by
  simp [mayWrite]

theorem manual_page (raw : Json) (sect name : String) (ok : manualPage raw = some (sect,name)) :
    sect.isEmpty = false ∧ sect.toList.all Char.isDigit = true ∧ Archive.safePart name = true := by
  simp [manualPage,Option.bind_eq_some_iff] at ok ⊢
  grind

theorem requires_owner (slot dest : String) (link : Option String)
    (ok : mayWrite slot dest true link false = true) :
    ∃ path, link = some path ∧ owns slot dest path = true := by
  cases link <;> simp_all [mayWrite]

theorem direct_bin (rel : String) (ok : isBin rel = true) :
    ∃ name, rel.splitOn "/" = ["bin",name] ∧ Archive.safePart name = true ∧ name.toLower ≠ ".git" := by
  unfold isBin at ok
  split at ok
  · rename_i name h
    exact ⟨name,h,by simpa using ok⟩
  · contradiction

theorem explicit_link (root : String) (t : Tree) (n : Node) (allowed : List String)
    (ok : external root t n allowed = true) :
    t.opts.global = true ∧ n.parent = some "" ∧ n.isLink = true ∧ n.realpath ∈ allowed ∧
      n.location = Location.dependency "" n.name := by
  simp [external,top] at ok
  grind

theorem safe_script (origin src rel part : String) (ok : relativeScript origin src = some rel)
    (mem : part ∈ rel.splitOn "/") : part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" := by
  apply safe_component rel part _ mem
  simp only [relativeScript] at ok
  split at ok <;> simp_all

end Vnpm.Install.GlobalLayout
