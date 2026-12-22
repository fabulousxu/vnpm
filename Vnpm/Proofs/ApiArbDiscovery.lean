import Vnpm.Api.ArbDiscovery
import Vnpm.Proofs.Extension

namespace Vnpm.Api.ArbDiscovery
open Graph.Extension

theorem automatic (root absolute : String) :
    paths root absolute "" = .ok [Config.Path.absolute absolute ".npm-extension.mjs",
      Config.Path.absolute absolute ".npm-extension.cjs"] := by
  simp [paths,Graph.Extension.plan,Except.mapError,Bind.bind,Except.bind,pure,Except.pure]

theorem root_mismatch (root absolute file : String) (neq : root ≠ absolute)
    (explicit : file.isEmpty = false) :
    paths root absolute file = .error (outside file) := by
  simp [paths,neq,explicit,throw,throwThe,MonadExceptOf.throw,Bind.bind,Except.bind]

theorem configured (root file path : String)
    (ok : paths root root file = .ok [path]) :
    Graph.Extension.plan root {file} = .ok (.explicit path) := by
  cases h : Graph.Extension.plan root {file} with
  | error => simp [paths,h,Except.mapError,Bind.bind,Except.bind] at ok
  | ok action =>
    cases action <;>
      simp [paths,h,Except.mapError,Bind.bind,Except.bind,pure,Except.pure,
        throw,throwThe,MonadExceptOf.throw] at ok
    simp [ok]

theorem within_root (root file path : String) (ok : paths root root file = .ok [path]) :
    path = Config.Path.absolute root file ∧
      (path = root ∨ path.startsWith (root ++ "/") = true) ∧
      (path.endsWith ".mjs" = true ∨ path.endsWith ".cjs" = true) :=
  (explicit_scope _ _ _ (configured root file path ok)).2

theorem explicit_missing (root file path : String) :
    select root file [path] [.bool false] =
      .error (problem (Graph.Extension.invalid file "was not found")) := by rfl

theorem automatic_exclusive (root file m c : String) (esm cjs : Bool) (out : Json)
    (ok : select root file [m,c] [.bool esm,.bool cjs] = .ok out) (has : out ≠ .null) :
    esm ≠ cjs := by
  cases esm <;> cases cjs <;>
    simp [select,choose,Except.mapError,Bind.bind,Except.bind,pure,Except.pure] at ok ⊢
  exact (has ok.symm).elim

theorem defaults_empty (root file m c : String) :
    select root file [m,c] [.bool false,.bool false] = .ok .null := by rfl

theorem defaults_ambiguous (root file m c : String) :
    ∃ e, select root file [m,c] [.bool true,.bool true] = .error e ∧
      e.code = "ENPMEXTENSIONDUP" := by
  simp [select,choose,Except.mapError,Bind.bind,Except.bind,problem]

theorem shape (root file : String) (candidates : List String) (found : List Json)
    (out : Json) (ok : select root file candidates found = .ok out) :
    candidates.length = found.length ∧ (found.length = 1 ∨ found.length = 2) := by
  unfold select at ok
  split at ok <;> simp_all

end Vnpm.Api.ArbDiscovery
