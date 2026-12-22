import Vnpm.Api.ArbDebug

namespace Vnpm.Api.ArbDebug

theorem enabled_iff (flag debug pkg event : String) (atRoot : Bool) :
    enabled flag debug pkg event atRoot = true ↔
    flag ≠ "0" ∧ (flag = "1" ∨ "arborist" ∈ words debug ∨
      (pkg = "@npmcli/arborist" ∧ (event = "test" ∨ event = "snap")) ∨ atRoot = true) := by
  simp [enabled,or_assoc]

theorem disabled (debug pkg event : String) (atRoot : Bool) :
    enabled "0" debug pkg event atRoot = false := by
  simp [enabled]

theorem opt_in (debug pkg event : String) (atRoot : Bool) :
    enabled "1" debug pkg event atRoot = true := by
  simp [enabled]

theorem in_library (flag debug pkg event : String) (on : flag ≠ "0") :
    enabled flag debug pkg event true = true := by
  simp [enabled,on]

theorem lifecycle (event debug : String) (unlisted : "arborist" ∉ words debug) :
    enabled "" debug "@npmcli/arborist" event false = true ↔
      event = "test" ∨ event = "snap" := by
  simp [enabled,unlisted]

theorem ansi (title : String) : decorate title true =
    "\x1b[31m" ++ decorate title false ++ "\x1b[39m" := by rfl

theorem repeat_title (pid title body line₁ line₂ : String) (color : Bool)
    (split : (JS.trim body).splitOn "\n" = [line₁,line₂]) :
    render pid title body color =
      JS.trim (label pid title color ++ line₁ ++ label pid title color ++ line₂) := by
  simp [render,split,String.append_assoc]

end Vnpm.Api.ArbDebug
