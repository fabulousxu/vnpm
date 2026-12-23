import Vnpm.Api.ArbGlobalBin
import Vnpm.Proofs.ApiArbReifyLink

namespace Vnpm.Api.ArbGlobalBin

theorem register_iff (top path : String) :
    plan (.arr [.str "register",.str top,.str path]) = .ok .null ↔
      ArbReifyGlobal.topLevel top = true ∧ ArbReifyLink.slot top = true ∧
      file (path.splitOn "/") = true := by
  simp [plan,require,register,owner,and_assoc]

theorem layout (parts : List String) (ok : file parts = true) :
    (∃ name, parts = ["bin",name] ∧ ArbReifyContents.bin name = true ∧
        ArbNodeBins.permitted name = true ∧ ArbNodeBins.key name = name) ∨
    (∃ folder name, parts = ["share","man",folder,name] ∧ ArbReifyContents.bin name = true ∧
        ArbNodeBins.page (.str name) = some (folder,name)) := by
  unfold file at ok
  split at ok
  · rename_i name
    exact .inl ⟨name,rfl,by simpa [and_assoc] using ok⟩
  · rename_i folder name
    exact .inr ⟨folder,name,rfl,by simpa using ok⟩
  · contradiction

theorem leaf_name (top path : String)
    (ok : plan (.arr [.str "register",.str top,.str path]) = .ok .null) :
    ∃ name, (path.splitOn "/").getLast? = some name ∧
      Archive.safePart name = true ∧ name.toLower ≠ ".git" := by
  have h := (register_iff top path).mp ok
  rcases layout _ h.2.2 with ⟨name,eq,bin,_⟩ | ⟨folder,name,eq,bin,_⟩
  all_goals
    refine ⟨name,by simp [eq],?_⟩
    simpa [ArbReifyContents.bin] using bin

theorem target_iff (top path : String) :
    plan (.arr [.str "target",.str top,.str path]) = .ok .null ↔
      owner top = true ∧ Install.BinLinks.safe path = true ∧
      path.startsWith (top ++ "/") = true := by
  simp [plan,require,target,and_assoc]

theorem components (top path part : String)
    (ok : plan (.arr [.str "target",.str top,.str path]) = .ok .null)
    (mem : part ∈ path.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" :=
  Install.BinLinks.safe_component path part ((target_iff top path).mp ok).2.1 mem

theorem outside (top path : String) (other : path.startsWith (top ++ "/") = false) :
    plan (.arr [.str "target",.str top,.str path]) = .error ArbReifyPath.outside := by
  simp [plan,require,target,other]

theorem unrelated (top path : String) (bad : ArbReifyGlobal.topLevel top = false) :
    plan (.arr [.str "register",.str top,.str path]) = .error ArbReifyPath.outside ∧
    plan (.arr [.str "target",.str top,.str path]) = .error ArbReifyPath.outside := by
  simp [plan,require,register,target,owner,bad]

end Vnpm.Api.ArbGlobalBin
