import Vnpm.Api.ArbReifyGlobal
import Vnpm.Proofs.ApiArbReifyLink

namespace Vnpm.Api.ArbReifyGlobal

theorem accepted (top path : String) (out : Json) :
    plan (.arr [.str "sparse", .str top, .str path]) = .ok out ↔
      topLevel top = true ∧ member top path = true ∧ ArbReifyLink.slot path = true ∧
      out = .arr ((path.splitOn "/").map Json.str) := by
  simp only [plan,sparse]
  split
  · rename_i h
    simp only [Bool.and_eq_true] at h
    have ok := h.2
    simp only [ArbReifyLink.slot,Bool.and_eq_true] at ok
    simp [ArbReifySparse.parts,ok.1,h.1.1,h.1.2,h.2,eq_comm]
  · simp_all [and_assoc]

theorem components (top path part : String) (out : Json)
    (ok : plan (.arr [.str "sparse",.str top,.str path]) = .ok out)
    (mem : part ∈ path.splitOn "/") :
    part ≠ ".." ∧ part ≠ "" ∧ part.toLower ≠ ".git" :=
  ArbReifyLink.slot_component path part ((accepted top path out).mp ok).2.2.1 mem

theorem registered_top (top path : String) (out : Json)
    (ok : plan (.arr [.str "sparse",.str top,.str path]) = .ok out) :
    ∃ name, top = "node_modules/" ++ name ∧ Package.Name.validOld name = true := by
  have h := ((accepted top path out).mp ok).1
  unfold topLevel at h
  split at h
  · rename_i name he
    exact ⟨name.copy, String.eq_append_of_dropPrefix?_string_eq_some he, h⟩
  · contradiction

theorem foreign (top path : String) (other : path ≠ top)
    (unrelated : path.startsWith (top ++ "/node_modules/") = false) :
    plan (.arr [.str "sparse",.str top,.str path]) = .error ArbReifyPath.outside := by
  simp [plan,sparse,member,other,unrelated]

theorem root (top : String) (valid : topLevel top = true) (slot : ArbReifyLink.slot top = true) :
    plan (.arr [.str "sparse",.str top,.str top]) =
      .ok (.arr ((top.splitOn "/").map Json.str)) :=
  (accepted top top _).mpr ⟨valid,by simp [member],slot,rfl⟩

theorem local_agreement (top path : String) (out : Json)
    (ok : plan (.arr [.str "sparse",.str top,.str path]) = .ok out) :
    ArbReifySparse.plan (.arr [.str "path",.str path]) = .ok out := by
  obtain ⟨a,b,c,_⟩ := (accepted top path out).mp ok
  simpa [plan,sparse,a,b,c,ArbReifySparse.plan] using ok

end Vnpm.Api.ArbReifyGlobal
