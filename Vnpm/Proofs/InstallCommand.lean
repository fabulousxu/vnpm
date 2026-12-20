import Vnpm.Install.Command

namespace Vnpm.Install.Command

open Config CLI

theorem find_dupes_dry (cfg : Layers) : dry cfg "find-dupes" = true := by
  simp [dry]

theorem dry_requested (cfg : Layers) (cmd : String) (enabled : cfg.flag "dry-run" = true) :
    dry cfg cmd = true := by
  simp [dry, enabled]

theorem global_ci_forbidden (cfg : Layers) (doc : CommandDoc) (args : List String)
    (ci : doc.path = "ci") (globalMode : cfg.isGlobal = true) :
    validate cfg doc args = some (commandError cfg "ECIGLOBAL" "`npm ci` does not work for global packages") := by
  simp [validate, ci, globalMode]

theorem no_bin_without_parent (t : Graph.Tree) (n : Graph.Node)
    (top : n.parent = none) : binFiles t n = [] := by
  simp [binFiles, binRoot, top]

end Vnpm.Install.Command
