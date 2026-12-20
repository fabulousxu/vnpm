import Vnpm.Runtime.PublishManifest
import Vnpm.Proofs.Archive
import Vnpm.Proofs.Object

namespace Vnpm.Package.PublishManifest

theorem supplied (pkg : Json) (src : Option (String × String))
    (explicit : Update.truthy (pkg.get "readme") = true) :
    readme pkg src = pkg := by simp [readme,explicit]

theorem missing (pkg : Json) (absent : Update.truthy (pkg.get "readme") = false) :
    (readme pkg none).get? "readme" = some (.str noReadme) := by
  simp [readme,absent,Json.get_set]

theorem from_file (pkg : Json) (name text : String) (absent : Update.truthy (pkg.get "readme") = false) :
    let out := readme pkg (some (name,text))
    out.get? "readmeFilename" = some (.str name) ∧
      out.get? "readme" = some (.str (if text.isEmpty then noReadme else text)) := by
  simp [readme,absent,Json.get_set]
  rw [Json.get_set_other (by decide),Json.get_set]

theorem existing_types (pkg : Json) (entry : String) (found : Bool)
    (existsField : pkg.get? "types" ≠ none ∨ pkg.get? "typings" ≠ none) :
    addTypes pkg entry found = pkg := by
  rcases existsField with l | r <;> simp [addTypes, *]

theorem no_file (pkg : Json) (entry : String) : addTypes pkg entry false = pkg := by
  simp [addTypes]

theorem discovered_type (pkg : Json) (entry : String)
    (left : pkg.get? "types" = none) (right : pkg.get? "typings" = none) :
    (addTypes pkg entry true).get? "types" = some (.str (Init.declarations entry)) := by
  simp [addTypes,left,right,Json.get_set]

end Vnpm.Package.PublishManifest

namespace Vnpm.Runtime.Publishing

theorem safe_ref (ref : String) (valid : refName ref = true) :
    ref.startsWith "refs/" = true ∧ ∀ part ∈ ref.splitOn "/", part ≠ ".." ∧ part ≠ "" := by
  obtain ⟨root,path⟩ := Bool.and_eq_true_iff.mp valid
  refine ⟨root,?_⟩
  intro part member
  have good := Vnpm.Archive.component_safe ⟨ref.splitOn "/",path⟩ part member
  exact ⟨good.2.2.1,by intro h; subst part; exact Bool.noConfusion good.1⟩

theorem reject_file (root : System.FilePath) (rel : String)
    (invalid : Vnpm.Archive.safePath (rel.splitOn "/") = false) :
    regular root rel = pure none := by
  simp [regular,invalid]

theorem invalid_declaration (root : System.FilePath) (rel : String)
    (invalid : Vnpm.Archive.safePath (rel.splitOn "/") = false) :
    hasDeclarations root rel = pure false := by
  simp [hasDeclarations,invalid]

end Vnpm.Runtime.Publishing
